# Town Runners

A native SwiftUI menu bar app for managing self-hosted GitHub Actions runners on a Mac. It groups Lima workers, dedicated builders, and a native macOS service. Select a runner to see its GitHub labels, group, host, and resources.

## Setup

Use macOS 26 or later on Apple silicon, Swift 6.2 or later, and Homebrew installations of Lima and GitHub CLI. Authenticate with `gh auth login`. The signed-in user needs read access to enterprise runners, organization repositories, Actions runs and jobs.

1. Create `~/Library/Application Support/TownRunners/` and copy [profile.example.json](profile.example.json) there as `profile.json`.
2. Replace the fictional names with your enterprise, organization, exact runner names, groups and local VM names. Optional `repositories` arrays restrict smart wake. Keep credentials out of the profile. Restart after editing.
3. Run `INSTALL_APP=1 ./script/build_and_run.sh --verify`. Choose the server rack in the menu bar. The gear opens automation and login settings.

A missing or invalid profile leaves automation inactive. The app manages existing services only. It expects one runner per dedicated Lima VM, a user LaunchAgent named `io.lima-vm.autostart.<vm>`, and worker logs in `/opt/actions-runner/_diag` inside each VM. The optional native runner uses the system LaunchDaemon named by `service` and its local `diagnostics` directory. Native control requires existing permission for noninteractive sudo for the specific launchctl and find operations. Avoid granting unrestricted sudo.

## Controls

| Preset | One-time request |
| --- | --- |
| Sleep | Stop all verified idle runners |
| Eco | Keep the first Linux worker on |
| Balanced | Run up to three Linux workers and native macOS |
| Full | Start every runner |

Stopping a VM shuts down all work on it and disables its automatic startup until restarted. The app checks GitHub immediately before shutdown. A new job can still arrive between that check and shutdown. Busy and unverified running machines stay on. Quitting pauses automation and leaves runners unchanged.

VM memory shows macOS resident memory against configured capacity. Shared pages can be counted more than once. The estimated amount released sums the last resident sizes of VMs stopped this session that remain off.

## Automation

Auto-sleep defaults to 30 minutes and checks recent worker logs. Smart wake defaults to on and can reverse a manual stop or Sleep. It requires the Mac to be awake and the app running. Launch at login is optional.

The monitor reads the latest 50 runs per repository, checks queued jobs in active runs and matches their labels and available group information. It rotates through six repositories plus a recently pushed repository per pass. Detection can take several minutes. Older runs and jobs outside the configured organization may be missed. Polling consumes GitHub API quota and pauses when quota is low. With smart wake on, automatic shutdown waits for coverage of all discovered repositories within the last 15 minutes.

Select a runner to see its last confirmed Smart Wake, including the triggering repository, workflow, job, local start time and a link to the GitHub run. The trigger records why the app started the runner. GitHub can assign the job to another worker. Only the newest automatic wake per runner is stored in local app preferences. Manual starts leave that record unchanged.

## Development

Run `swift test -c release` for simulated operations. Set `TOWN_RUNNERS_LOCAL=1` to include live read-only checks. The build script uses an available Apple Development identity or ad hoc signing. Set `CODE_SIGN_IDENTITY` to choose an identity. The installed bundle and signing material stay outside Git.

The parser and file watcher in Sources/Limac are from [Limac](https://github.com/ahmetb/limac/tree/f7b88236b58c5ec2cccdcd850454fdb68c0658ce/Sources/Limac). See [Limac-LICENSE](Limac-LICENSE) for the MIT notice.
