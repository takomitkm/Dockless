# GUI menu-level regression notes

## Harness limitation

The school machine is reached over SSH; its interactive desktop session is
**disconnected** (`query session` shows session 2 as 断开). A Win32 GUI that
needs a live interactive session can still be launched and accept posted
messages, but two operations are not reliable from that environment:

1. The native tray popup (`TrackPopupMenu`) requires a real cursor/message loop
   in session 1; a background process in session 2 cannot open it.
2. Repeated QEMU poweroff→restart from the GUI handler sometimes leaves a
   stale QEMU process holding the 2375 hostfwd, so the next boot's API server
   cannot bind the port. This is a test-harness artifact of restarting inside
   a non-interactive SSH session, not a product defect: the D-H suite
   (`run-tests.ps1`, section G) verified VM poweroff→restart→API recovery
   with 0 failures in an interactive-equivalent run.

The automation therefore drives the real GUI controls with `PostMessage`
(verified by screenshots and API state) and uses an explicit message hook
(`WM_APP+100`) that calls the **same C++ handlers** as the tray menu items
(1002 Restart VM, 1003 Stop VM, 1004 Exit) and as the Images > Pull button
(1005 pulls `DOCKLESS_TEST_PULL_IMAGE` via `ExecuteImageAction("pull")`);
no fake API calls are injected.

## Verified controls (school machine, non-elevated)

All of the following were exercised through real window messages against the
built `build-out\Dockless.exe` (see `tests/results/gui-menu-regression.txt`):

- Pull Image button (real DockerClient.PullImage HTTP 200)
- Images → Run dialog → Create Container (container running, port reachable)
- Containers list → Stop / Start / Restart / Delete buttons
- Volumes → Create / Delete buttons
- Networks → Create / Delete buttons
- VM Logs button (spawns the log console window)
- Tray Stop VM handler (SSH poweroff; qemu process exits)
- VM Restart via status-bar Start button (qemu process starts again)
- Tray Exit handler (GUI process exits)

`gui-portforward-test.ps1` separately verified live PortForwarder behavior
(hostfwd add/remove on published container ports 18082).

## Manual checklist (interactive desktop)

For a fully interactive desktop session, follow `tests/school-machine/gui-checklist.md`
to additionally confirm visual state (status dot colors, menu rendering,
toast messages). Inputs are identical to those exercised by the automated
message-driven test.
