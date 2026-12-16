# Vite+ Issue #3681 Reproduction

On Windows, run a package script that deletes the Vite Task cache through `vp run --no-cache`. The deletion fails with `EPERM`, because the `vp run` process holds the cache database open.

Issue: [voidzero-dev/vite-plus#3681](https://github.com/voidzero-dev/vite-plus/issues/3681)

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

`vm/winvm.sh` drives a Windows guest in [UTM](https://mac.getutm.app/). It does not create the virtual machine.

### Before you start

1. Install UTM. Make sure that `utmctl` is on `PATH`.
2. Create a Windows 11 virtual machine in UTM. Set its network mode to "Shared Network".
3. Create a Windows user that is a member of Administrators.
4. Make sure that the host has an SSH key pair. The default public key is `~/.ssh/id_ed25519.pub`.

### Set up the guest one time

```sh
export WINVM_NAME="<name from utmctl list>"
export WINVM_USER="<Windows user name>"

vm/winvm.sh up
vm/winvm.sh bootstrap
```

`bootstrap` prints one line. Sign in to Windows, open PowerShell with "Run as administrator", and type that line. The guest then downloads `vm/guest-bootstrap.ps1` from the host and runs it. The script does these steps:

1. It installs and starts OpenSSH Server, and opens TCP port 22 in the firewall.
2. It adds the public key of the host to the authorized keys.
3. It installs the Visual C++ runtime if `vcruntime140.dll` is missing. Without this file, `vp.exe` 1.9.0 exits with `0xC0000135` and prints nothing.
4. It installs Vite+ if `vp` is not on `PATH`.

`bootstrap` stops when SSH works. You can run the script again: it skips the steps that are complete.

The host serves the script only on the address of the UTM shared network, so other machines on the LAN cannot get it. The served copy is in a temporary directory under `/tmp`, and `bootstrap` deletes it on exit.

You must type the line by hand, because copy and paste between the host and the guest needs the SPICE guest tools. `utmctl exec` and `utmctl ip-address` need the QEMU guest agent. This tool needs neither.

### Run the reproduction in the guest

```sh
vm/winvm.sh run
```

This command copies `package.json`, `clean-cache.cjs`, and `reproduce.ps1` to `repro-vite-plus-3681` in the home directory of the Windows user, and runs `reproduce.ps1`. Its exit code is the exit code of `reproduce.ps1`.

### Other commands

```sh
vm/winvm.sh ip            # Print the IP address of the guest.
vm/winvm.sh ssh           # Open a shell in the guest.
vm/winvm.sh ssh whoami    # Run one command in the guest.
vm/winvm.sh down          # Stop the virtual machine.
```

### Settings

| Variable           | Use                                                              | Default                             |
| ------------------ | ---------------------------------------------------------------- | ----------------------------------- |
| `WINVM_NAME`       | Name of the UTM virtual machine (`up`, `down`)                   | none                                |
| `WINVM_USER`       | Windows user name (`bootstrap`, `ssh`, `run`)                    | none                                |
| `WINVM_HOST`       | IP address of the guest                                          | found on the UTM shared network     |
| `WINVM_KEY`        | SSH public key file                                              | `~/.ssh/id_ed25519.pub`             |
| `WINVM_VP_VERSION` | Vite+ version that `bootstrap` installs: a version, `latest`, or `skip` | `latest`                     |
| `WINVM_PORT`       | Port of the temporary HTTP server                                | `8000`                              |

To find the guest, the tool reads the ARP table of the UTM bridge interface and selects the first address with an open port 22. If more than one guest is in operation, set `WINVM_HOST`.
