# RLOG worker

`comma-rlog-worker` is a standalone macOS arm64 command-line worker that the app launches as a child process. It includes Python, pycapnp, zstandard and the pinned official Cereal schema; the user does not install Python, Homebrew or a device-side component.

## Build

The build machine needs Python 3.12 and network access to install the exact pinned wheels. This requirement does not apply to app users.

```sh
Workers/RLogWorker/build_worker.sh
```

The output is `.build/rlog-worker/comma-rlog-worker`. The app bundler copies that single executable to `Comma Dash Cam.app/Contents/Helpers/comma-rlog-worker`.

## Process invocation

The worker accepts one local zstd log file or one zstd member inside a ZIP. It never extracts the archive member to disk and never writes to the source. The source path and telemetry values are not written to its output.

```sh
comma-rlog-worker --input /path/to/rlog.zst
comma-rlog-worker --archive /path/to/routes.zip --member route/segment/rlog.zst
```

On success, stdout contains exactly one JSON object matching the Swift client's summary contract:

```json
{
  "schemaCommit": "a3cfccff8f954aedef231f200686c9dfa88dde6c",
  "clockField": "Event.logMonoTime",
  "clockUnit": "nanoseconds",
  "eventCount": 0,
  "timestampCount": 0,
  "timestampRange": {"min": null, "max": null},
  "services": [{"name": "carState", "count": 0, "timestampSamples": []}]
}
```

`timestampSamples` contains at most the first eight unmodified `Event.logMonoTime` values for each service. Fields and sensor values are not exported by this initial slice. Fork-specific `customReserved*` variants are reported as `unknown`; the official base schema does not assign them a universal meaning. With `--progress`, the worker writes actual event-count checkpoints to stderr. Errors go to stderr and use a nonzero exit code; no partial success summary is emitted.

The decompressor reads 1 MiB at a time. Each Cap'n Proto frame is bounded to 128 MiB and no more than 512 segments. The input is read sequentially; the summary retains only service counters and eight timestamp samples per service.

See `SCHEMA_PROVENANCE.md`, `requirements-lock.txt` and `THIRD_PARTY_NOTICES.md` for exact source and licensing.
