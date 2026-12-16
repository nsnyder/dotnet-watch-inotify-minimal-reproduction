# `dotnet watch` hot reload exhausts inotify instances on SDK 10.0.400 (Ubuntu)

On Linux, `dotnet watch` with hot reload crashes shortly after startup on SDK **10.0.400**
with:

```text
dotnet watch ❌ An unexpected error occurred: System.IO.IOException: The configured user limit (128)
on the number of inotify instances has been reached, or the per-process limit on the number of open
file descriptors has been reached.
   at System.IO.FileSystemWatcher.StartRaisingEvents()
   at Microsoft.DotNet.Watch.EventBasedDirectoryWatcher.set_EnableRaisingEvents(Boolean value)
   at Microsoft.DotNet.Watch.FileWatcher.Watch(IEnumerable`1 filePaths, Boolean containingDirectories, Boolean includeSubdirectories)
   at Microsoft.DotNet.Watch.FileWatcher.WatchContainingDirectories(IEnumerable`1 filePaths, Boolean includeSubdirectories)
   at Microsoft.DotNet.Watch.EvaluationResult.WatchFileItems(FileWatcher fileWatcher)
   at Microsoft.DotNet.Watch.HotReloadDotNetWatcher.WatchAsync(CancellationToken shutdownCancellationToken)
```

The same project runs fine on SDK **10.0.116**. Whether the crash happens on 10.0.400 depends on
a detail that looks irrelevant: **the file names of the `.cs` files that sit directly in the root
folder of a referenced library project**, relative to the names of that library's subfolders.

## The two projects

`generate.sh` creates two projects that are identical except for two file names:

| | `bad/` | `good/` |
|---|---|---|
| Root files in `Lib/` | `WebApplicationBuilderExtensions.cs`, `WebApplicationExtensions.cs` | `0_WebApplicationBuilderExtensions.cs`, `0_WebApplicationExtensions.cs` |
| Sorts relative to the subfolders (`Model1` ... `Model80`) | **after** them | **before** them |

Each project has:

- `Host/`: a minimal `Microsoft.NET.Sdk.Web` app that references `Lib`. This is what you run
  `dotnet watch` on.
- `Lib/`: a plain class library with 80 flat folders (`Model1` ... `Model80`, no nesting), one
  small class in each, plus the two root-level files above.

The class names and contents are the same in both projects. Only the root file names differ.

## The four cases

Measured with the default `fs.inotify.max_user_instances=128`:

| # | SDK | Project | Result | `inotify_init1` calls | Distinct fds |
|---|---|---|---|---|---|
| 1 | 10.0.400 | bad | **Crashes** (`EMFILE`, exception above) | 112 (the last one failed) | 111 |
| 2 | 10.0.116 | bad | Works | 132 | 82 |
| 3 | 10.0.400 | good | Works | 56 | 55 |
| 4 | 10.0.116 | good | Works | 52 | 52 |

How to read the last two columns: each `FileSystemWatcher` takes one inotify instance, so the
number of calls is the number of watchers created. If the number of distinct fd numbers is
**lower** than the number of calls, watchers were closed and their fd numbers reused, so only that
many were ever open at once.

- **Case 1 (10.0.400 / bad):** about 111 watchers are open at once, none are released in time, and
  the process hits the limit. This is the bug.
- **Case 2 (10.0.116 / bad):** it creates just as many watchers (132 calls) but releases them as it
  goes (82 distinct fds), so it never gets near the limit.
- **Cases 3 and 4 (good):** only about 55 are needed on either SDK.

## Run it

Requirements: Linux (tested on WSL2/Ubuntu, kernel 6.6), `strace`, and two SDKs installed side by
side: 10.0.400 and 10.0.116.

Run all cases, with some diagnostic output:
```bash
./run-all.sh
```

Run a specific case, without the wrapping diagnostics:
```bash
cd ./[good or bad]/Host
[dotnet binary path] watch --non-interactive --no-launch-profile
```

By default `run-all.sh` uses the first `dotnet` on `PATH` for the 10.0.400 rows and
`/usr/bin/dotnet` for the 10.0.116 rows. Override with
`DOTNET_400=/path/to/dotnet DOTNET_116=/path/to/dotnet ./run-all.sh`. `SECS=40` makes each run
longer (default 30).

To run a single case and watch the live `dotnet watch` output:

```bash
./run-test.sh bad  "$(command -v dotnet)" 400-bad  30
./run-test.sh good /usr/bin/dotnet       116-good 30
```

Each run starts `dotnet watch` under `strace` (which logs only `inotify_init`/`inotify_init1`
calls) for a fixed time, then kills only its own process group. Logs go to `results/`.

Notes:

- Make sure nothing else is running `dotnet watch` (or anything else holding many inotify
  instances) while you test. `run-all.sh` prints the number of instances held before each run; a
  clean baseline is about 2-10. Other holders shrink the headroom and can make a passing case look
  like a crash.
- The app listens on a random loopback port and does nothing else. `--no-launch-profile` is used
  so no browser is launched.
