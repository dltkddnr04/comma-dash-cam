#!/usr/bin/env python3
"""Stream one local RLOG/QLOG zstd stream and emit an aggregate JSON summary."""
from __future__ import annotations

import argparse
import json
import math
import re
import struct
import sys
import zipfile
from collections import defaultdict
from contextlib import ExitStack
from pathlib import Path
from typing import BinaryIO

import capnp
import zstandard


SCHEMA_COMMIT = "a3cfccff8f954aedef231f200686c9dfa88dde6c"
CLOCK_FIELD = "Event.logMonoTime"
CLOCK_UNIT = "nanoseconds"
READ_SIZE = 1 << 20
MAX_SEGMENTS = 512
MAX_FRAME_BYTES = 128 * 1024 * 1024
SAMPLE_LIMIT = 8
PROGRESS_INTERVAL = 1_000_000


class WorkerError(Exception):
    """An input or framing error suitable for concise CLI reporting."""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--input", type=Path, help="local .rlog.zst or .qlog.zst file")
    source.add_argument("--archive", type=Path, help="local ZIP containing a zstd log member")
    parser.add_argument("--member", help="exact ZIP member path; required with --archive")
    parser.add_argument("--progress", action="store_true", help="write real event counts to stderr")
    parser.add_argument(
        "--camera-index-output",
        type=Path,
        help="write camera EncodeIndex records as NDJSON to this path while preserving the summary on stdout",
    )
    parser.add_argument(
        "--gps-output",
        type=Path,
        help="write valid gpsLocation and gpsLocationExternal samples as NDJSON to this path",
    )
    parser.add_argument(
        "--signal-path",
        help="extract one schema-backed scalar path such as carState.vEgo (requires --signal-output)",
    )
    parser.add_argument(
        "--signal-output",
        type=Path,
        help="write selected scalar samples as NDJSON to this path",
    )
    args = parser.parse_args()
    if args.archive is not None and not args.member:
        parser.error("--member is required with --archive")
    if args.input is not None and args.member:
        parser.error("--member can only be used with --archive")
    if bool(args.signal_path) != bool(args.signal_output):
        parser.error("--signal-path and --signal-output must be used together")
    return args


def schema_directory() -> Path:
    frozen_root = getattr(sys, "_MEIPASS", None)
    if frozen_root:
        candidates = [Path(frozen_root) / "resources" / "schema"]
    else:
        candidates = [Path(__file__).resolve().parent / "resources" / "schema"]
    for candidate in candidates:
        if (candidate / "log.capnp").is_file():
            return candidate
    raise WorkerError("Bundled Cereal schema resources are missing from this worker build.")


def open_zstd_reader(stack: ExitStack, args: argparse.Namespace) -> BinaryIO:
    if args.input is not None:
        path = args.input.expanduser()
        if not path.is_file():
            raise WorkerError("The selected log file does not exist or is not a regular file.")
        if path.suffix.lower() != ".zst":
            raise WorkerError("The selected file must use the .zst suffix.")
        compressed = stack.enter_context(path.open("rb"))
    else:
        archive_path = args.archive.expanduser()
        if not archive_path.is_file():
            raise WorkerError("The selected ZIP archive does not exist or is not a regular file.")
        archive = stack.enter_context(zipfile.ZipFile(archive_path, "r"))
        try:
            compressed = stack.enter_context(archive.open(args.member, "r"))
        except (KeyError, OSError, zipfile.BadZipFile) as exc:
            raise WorkerError("The requested ZIP member could not be opened.") from exc

    try:
        return stack.enter_context(
            zstandard.ZstdDecompressor().stream_reader(
                compressed,
                read_size=READ_SIZE,
                read_across_frames=True,
                closefd=False,
            )
        )
    except zstandard.ZstdError as exc:
        raise WorkerError("The selected input is not a readable Zstandard stream.") from exc


def read_exact(stream: BinaryIO, count: int, *, clean_eof: bool = False, frame_index: int) -> bytes | None:
    chunks = bytearray()
    while len(chunks) < count:
        part = stream.read(count - len(chunks))
        if not part:
            if clean_eof and not chunks:
                return None
            raise WorkerError(
                f"Truncated Cap'n Proto frame {frame_index}: expected {count} bytes, got {len(chunks)}."
            )
        chunks.extend(part)
    return bytes(chunks)


def read_frame(stream: BinaryIO, frame_index: int) -> bytes | None:
    first = read_exact(stream, 4, clean_eof=True, frame_index=frame_index)
    if first is None:
        return None
    segment_count = struct.unpack("<I", first)[0] + 1
    if segment_count < 1 or segment_count > MAX_SEGMENTS:
        raise WorkerError(f"Frame {frame_index} declares an invalid {segment_count}-segment table.")

    size_table = read_exact(stream, segment_count * 4, frame_index=frame_index)
    assert size_table is not None
    word_counts = struct.unpack(f"<{segment_count}I", size_table)
    if any(words == 0 for words in word_counts):
        raise WorkerError(f"Frame {frame_index} contains a zero-sized segment.")

    body_word_count = sum(word_counts)
    body_byte_count = body_word_count * 8
    unpadded_header_bytes = 4 + segment_count * 4
    padding_byte_count = (8 - (unpadded_header_bytes % 8)) % 8
    frame_byte_count = unpadded_header_bytes + padding_byte_count + body_byte_count
    if frame_byte_count > MAX_FRAME_BYTES:
        raise WorkerError(
            f"Frame {frame_index} exceeds the configured {MAX_FRAME_BYTES}-byte safety limit."
        )

    padding = read_exact(stream, padding_byte_count, frame_index=frame_index)
    body = read_exact(stream, body_byte_count, frame_index=frame_index)
    assert padding is not None and body is not None
    return first + size_table + padding + body


def load_event_schema(schema_dir: Path):
    try:
        return capnp.load(
            str(schema_dir / "log.capnp"),
            imports=[str(schema_dir), str(schema_dir / "include")],
        )
    except Exception as exc:
        raise WorkerError("The bundled Cereal schema could not be loaded.") from exc


CAMERA_INDEX_SERVICES = {
    "narrowRoadEncodeIdx",
    "cabinEncodeIdx",
    "wideRoadEncodeIdx",
    "qNarrowRoadEncodeIdx",
    "livestreamNarrowRoadEncodeIdx",
    "livestreamWideRoadEncodeIdx",
    "livestreamCabinEncodeIdx",
}
GPS_SERVICES = {"gpsLocation", "gpsLocationExternal"}
MAX_GPS_OUTPUT_BYTES = 8 * 1024 * 1024
MAX_SIGNAL_OUTPUT_BYTES = 8 * 1024 * 1024
SIGNAL_COMPONENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def resolve_signal_path(event_schema, path: str):
    """Validate a dotted Event service/field path and return its terminal scalar kind."""
    components = path.split(".")
    if len(components) < 2 or any(not SIGNAL_COMPONENT.fullmatch(item) for item in components):
        raise WorkerError("Signal paths must use service.field[.nested] identifiers.")

    fields = event_schema.Event.schema.fields
    service = components[0]
    if service not in fields or fields[service].proto.which() != "slot" or fields[service].proto.slot.type.which() != "struct":
        raise WorkerError("The requested signal service is not a struct in the bundled schema.")
    current_schema = fields[service].schema
    for index, component in enumerate(components[1:]):
        field = current_schema.fields.get(component)
        if field is None or field.proto.which() != "slot":
            raise WorkerError("The requested signal field is not present in the bundled schema.")
        kind = field.proto.slot.type.which()
        is_terminal = index == len(components) - 2
        if is_terminal:
            if kind not in {"bool", "int8", "int16", "int32", "int64", "uint8", "uint16", "uint32", "uint64", "float32", "float64"}:
                raise WorkerError("The selected signal must be a numeric or Boolean scalar.")
            return service, components, kind
        if kind != "struct":
            raise WorkerError("Every intermediate signal field must be a struct.")
        current_schema = field.schema


def scalar_signal_record(path: str, components: list[str], scalar_kind: str, timestamp: int, event) -> dict[str, object]:
    valid = bool(event.valid)
    value: bool | int | float | None = None
    if valid:
        selected = event
        for component in components:
            selected = getattr(selected, component)
        if scalar_kind == "bool":
            value = bool(selected)
        else:
            value = int(selected) if scalar_kind.startswith(("int", "uint")) else float(selected)
            if isinstance(value, float) and not math.isfinite(value):
                value = None
    return {
        "kind": "scalarSignal",
        "path": path,
        "logMonoTime": timestamp,
        "valid": valid,
        "value": value,
    }


def camera_index_record(service: str, timestamp: int, event) -> dict[str, object]:
    index = getattr(event, service)
    try:
        index_type = str(index.type)
    except (AttributeError, capnp.KjException):
        index_type = "unknown"
    return {
        "kind": "cameraEncodeIndex",
        "service": service,
        "logMonoTime": timestamp,
        "frameId": int(index.frameId),
        "encodeId": int(index.encodeId),
        "segmentNum": int(index.segmentNum),
        "segmentId": int(index.segmentId),
        "segmentIdEncode": int(index.segmentIdEncode),
        "timestampSof": int(index.timestampSof),
        "timestampEof": int(index.timestampEof),
        "flags": int(index.flags),
        "length": int(index.len),
        "type": index_type,
    }


def gps_record(service: str, timestamp: int, event) -> dict[str, object] | None:
    """Return a GPS row only when both event and GPS fix are marked valid."""
    if timestamp <= 0 or not bool(event.valid):
        return None

    location = getattr(event, service)
    if not bool(location.hasFix):
        return None
    latitude = float(location.latitude)
    longitude = float(location.longitude)
    if not (math.isfinite(latitude) and math.isfinite(longitude)):
        return None
    if not (-90.0 <= latitude <= 90.0 and -180.0 <= longitude <= 180.0):
        return None

    try:
        source = str(location.source)
    except (AttributeError, capnp.KjException):
        source = "unknown"
    def finite_or_none(value: float) -> float | None:
        return value if math.isfinite(value) else None

    numeric_fields = {
        "altitude": finite_or_none(float(location.altitude)),
        "speed": finite_or_none(float(location.speed)),
        "bearingDeg": finite_or_none(float(location.bearingDeg)),
        "horizontalAccuracy": finite_or_none(float(location.horizontalAccuracy)),
        "verticalAccuracy": finite_or_none(float(location.verticalAccuracy)),
        "bearingAccuracyDeg": finite_or_none(float(location.bearingAccuracyDeg)),
        "speedAccuracy": finite_or_none(float(location.speedAccuracy)),
    }
    velocity_ned = [finite_or_none(float(value)) for value in location.vNED]
    # logMonoTime is the canonical event clock. unixTimestampMillis is retained
    # as a separate source-provided UTC-like timestamp, never synthesized.
    return {
        "kind": "gpsLocation",
        "service": service,
        "logMonoTime": timestamp,
        "unixTimestampMillis": int(location.unixTimestampMillis),
        "source": source,
        "flags": int(location.flags),
        "hasFix": True,
        "latitude": latitude,
        "longitude": longitude,
        **numeric_fields,
        "satelliteCount": int(location.satelliteCount),
        "vNED": velocity_ned,
    }


def summarize(
    stream: BinaryIO,
    event_schema,
    progress: bool,
    camera_index_output: Path | None = None,
    gps_output: Path | None = None,
    signal_path: str | None = None,
    signal_output: Path | None = None,
    signal_spec=None,
) -> dict[str, object]:
    event_count = 0
    timestamp_count = 0
    timestamp_min: int | None = None
    timestamp_max: int | None = None
    service_counts: dict[str, int] = defaultdict(int)
    timestamp_samples: dict[str, list[int]] = defaultdict(list)

    index_writer = camera_index_output.open("w", encoding="utf-8", newline="\n") if camera_index_output else None
    gps_writer = gps_output.open("w", encoding="utf-8", newline="\n") if gps_output else None
    signal_writer = signal_output.open("w", encoding="utf-8", newline="\n") if signal_output else None
    index_bytes = 0
    gps_bytes = 0
    signal_bytes = 0
    try:
        while True:
            frame = read_frame(stream, event_count)
            if frame is None:
                break

            try:
                with event_schema.Event.from_bytes(frame) as event:
                    timestamp = int(event.logMonoTime)
                    try:
                        service = str(event.which())
                        if service.startswith("customReserved"):
                            # These wire slots are reserved in official openpilot schemas;
                            # a fork may assign their meanings differently.
                            service = "unknown"
                    except capnp.KjException:
                        # Keep event/timestamp accounting when a later fork adds a union tag.
                        service = "unknown"
                    if index_writer is not None and service in CAMERA_INDEX_SERVICES:
                        record = camera_index_record(service, timestamp, event)
                        line = json.dumps(record, separators=(",", ":"), sort_keys=True) + "\n"
                        index_bytes += len(line.encode("utf-8"))
                        if index_bytes > 8 * 1024 * 1024:
                            raise WorkerError("Camera index exceeds the 8 MiB limit. Select one segment log.")
                        index_writer.write(line)
                    if gps_writer is not None and service in GPS_SERVICES:
                        record = gps_record(service, timestamp, event)
                        if record is not None:
                            line = json.dumps(record, separators=(",", ":"), sort_keys=True, allow_nan=False) + "\n"
                            gps_bytes += len(line.encode("utf-8"))
                            if gps_bytes > MAX_GPS_OUTPUT_BYTES:
                                raise WorkerError("GPS export exceeds the 8 MiB limit. Select one segment log.")
                            gps_writer.write(line)
                    if signal_writer is not None and signal_spec is not None and service == signal_spec[0]:
                        record = scalar_signal_record(signal_path, signal_spec[1], signal_spec[2], timestamp, event)
                        line = json.dumps(record, separators=(",", ":"), sort_keys=True, allow_nan=False) + "\n"
                        signal_bytes += len(line.encode("utf-8"))
                        if signal_bytes > MAX_SIGNAL_OUTPUT_BYTES:
                            raise WorkerError("Scalar signal export exceeds the 8 MiB limit. Select one segment log.")
                        signal_writer.write(line)
            except WorkerError:
                raise
            except Exception as exc:
                raise WorkerError(f"Cap'n Proto event {event_count} could not be decoded.") from exc

            event_count += 1
            timestamp_count += 1
            service_counts[service] += 1
            if len(timestamp_samples[service]) < SAMPLE_LIMIT:
                timestamp_samples[service].append(timestamp)
            timestamp_min = timestamp if timestamp_min is None else min(timestamp_min, timestamp)
            timestamp_max = timestamp if timestamp_max is None else max(timestamp_max, timestamp)

            if progress and event_count % PROGRESS_INTERVAL == 0:
                print(f"parsed {event_count} events", file=sys.stderr, flush=True)
    finally:
        if index_writer is not None:
            index_writer.close()
        if gps_writer is not None:
            gps_writer.close()
        if signal_writer is not None:
            signal_writer.close()

    services = [
        {
            "name": name,
            "count": service_counts[name],
            "timestampSamples": timestamp_samples[name],
        }
        for name in sorted(service_counts)
    ]
    return {
        "schemaCommit": SCHEMA_COMMIT,
        "clockField": CLOCK_FIELD,
        "clockUnit": CLOCK_UNIT,
        "eventCount": event_count,
        "timestampCount": timestamp_count,
        "timestampRange": {"min": timestamp_min, "max": timestamp_max},
        "services": services,
    }


def main() -> int:
    args = parse_args()
    try:
        schema = load_event_schema(schema_directory())
        signal_spec = resolve_signal_path(schema, args.signal_path) if args.signal_path else None
        with ExitStack() as stack:
            stream = open_zstd_reader(stack, args)
            summary = summarize(
                stream, schema, args.progress, args.camera_index_output, args.gps_output,
                args.signal_path, args.signal_output, signal_spec,
            )
        print(json.dumps(summary, separators=(",", ":"), sort_keys=True), flush=True)
        return 0
    except (WorkerError, OSError, zstandard.ZstdError, zipfile.BadZipFile) as exc:
        print(f"RLOG worker: {exc}", file=sys.stderr, flush=True)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
