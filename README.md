# Vite+ Issue #3681 Reproduction

On Windows, run a package script that deletes the Vite Task cache through `vp run --no-cache`. The deletion fails with `EPERM`, because the `vp run` process holds the cache database open.

Issue: [voidzero-dev/vite-plus#3681](https://github.com/voidzero-dev/vite-plus/issues/3681)

## Summary

| Item        | Value                                                                    |
| ----------- | ------------------------------------------------------------------------ |
| Environment | Windows 11 ARM64 (UTM guest), Vite+ 1.9.0 (global CLI), Node.js 26.15.0  |
| Project     | `package.json` with one script: `"clean-cache": "node clean-cache.cjs"`  |
| Script      | `clean-cache.cjs` deletes `node_modules/.vite/task-cache` with `rmSync`  |

| Command                         | Result of `rmSync`                                                     | Exit code |
| ------------------------------- | ---------------------------------------------------------------------- | --------- |
| `vp run --no-cache clean-cache` | `EPERM, Permission denied: '...\node_modules\.vite\task-cache'`       | 1         |
| `vp node --run clean-cache`     | ok                                                                     | 0         |

- `vp run` prints `⊘ cache disabled`, but it creates the cache directory and holds `cache.db` open while the script runs.
- The same script deletes the directory when `vp node --run` starts it. Thus the `vp run` process is the only holder of the lock.
- On Linux and macOS, the script can delete open files, so the failure occurs only on Windows.

## Run the reproduction

You need Windows and a global Vite+ installation. This reproduction was tested on Windows 11 ARM64 with Vite+ 1.9.0 and Node.js 26.15.0.

```powershell
powershell -ExecutionPolicy Bypass -File reproduce.ps1
```

The script runs two commands in this directory:

1. Trigger: `vp run --no-cache clean-cache`
2. Control: `vp node --run clean-cache`

Both commands run `clean-cache.cjs`, which deletes `node_modules/.vite/task-cache`.

## Read the results

The script returns these exit codes:

- `0`: Reproduced. The trigger failed with `EPERM`, and the control deleted the cache.
- `2`: Not reproduced. The trigger deleted the cache.
- `1`: Another failure occurred.

A reproduced run prints this output:

```text
=== trigger: vp run --no-cache clean-cache ===
$ node clean-cache.cjs ⊘ cache disabled
cache dir exists during run: true
rmSync failed: EPERM EPERM, Permission denied: 'C:\Users\lab\repro-vite-plus-3681\node_modules\.vite\task-cache'
exit=1
=== control: vp node --run clean-cache ===
cache dir exists during run: true
rmSync: ok
exit=0
=== result ===
REPRODUCED: vp run --no-cache holds the task cache open, and the script cannot delete it.
```

The output shows `⊘ cache disabled`, but the cache directory exists during the script. `vp run` opens `node_modules/.vite/task-cache/v<N>/cache.db` before it runs a task, also with `--no-cache`, and closes it after the last task. Windows does not delete a directory that contains an open file. `vp node --run` does not use Vite Task, so it does not open the cache.

The cause is in [voidzero-dev/vite-task](https://github.com/voidzero-dev/vite-task): `Session::execute_graph` in `crates/vt/src/session/execute/scheduler.rs` calls `self.cache()` for each run.

## Run in a Windows virtual machine from macOS

Use [naokihaba/winvm](https://github.com/naokihaba/winvm) to run this reproduction in a Windows guest in UTM. Set up the guest as its README shows, then run this command in the winvm directory:

```sh
./winvm.sh run path/to/repro-vite-plus-3681
```

The exit code is the exit code of `reproduce.ps1`.
