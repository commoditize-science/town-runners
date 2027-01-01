# Town Runners

Town Runners is a native macOS menu bar app for self-hosted GitHub Actions runners and local development. Home and six tabs share one menu. Only **Runners** uses GitHub and runner automation.

## Home

Select **Home** in the header for chip, core count, physical RAM and macOS version. The overview refreshes every three seconds while visible. CPU is the share of total processor capacity. Memory estimates anonymous, wired and compressed memory minus purgeable pages. Thermal state and memory pressure come from macOS. Thermal state reflects the whole Mac and does not identify a specific heat source.

Each card names the four largest consumers. **Details** shows user, system and idle CPU or app, wired and compressed memory. Select an app or service to inspect its process IDs and open the corresponding controls for recognized stacks, VMs, containers, models and runners.

Sort **Apps & services** by CPU or RAM. Rows group app helpers and matched development processes. CPU percentages in rows are per core. RAM uses the macOS physical footprint where available. **≈** marks totals containing a resident memory estimate. Shared memory, compression and sampling intervals mean the process list will not sum to the system cards.

## Local resources

- **Models** lists installed local Ollama models at `127.0.0.1:11434`. A switch loads a model using Ollama’s default idle timeout or unloads it without deleting the files. Sizes show disk usage when off and Ollama’s reported memory when loaded.
- **Containers** lists existing Docker containers in the selected local Unix socket context. Groups come from a matching stack, the optional `townrunners.stack` label, or the Compose project label, in that order. Unlabelled containers appear under **Standalone**. Stack-owned containers link to **Stacks** for dependency checks. Other switches start or stop the individual container by ID.
- **VMs** lists local Lima and Multipass machines. Stopping a VM requires confirmation. Runner machines link to **Runners** for GitHub job checks. Protected Lima instances are read-only.
- **Network** shows interface addresses, macOS VPN status, Tailscale status and peers, and mounted SMB, AFP, NFS and WebDAV shares by server. When the Tailscale backend is stopped, cached peers appear as saved. A mounted share may be unreachable. The view also lists attached USB devices and connected Bluetooth peripherals with battery levels when available. While Network is open, the app listens for Bambu Lab announcements on UDP port 2021. A printer marked **Seen on LAN** announced itself within the last minute. This does not verify printer identity or job status. No printer commands are sent.

Stacks, Containers and VMs refresh about every five seconds while visible. Models and Network refresh every ten seconds. Search filters long lists by name, group or detail. Use the refresh button for an immediate update. Local inventories stay on your Mac.

## Stacks

Open **Stacks → Add stack**, select a trusted JSON file and review the commands before adding it. The app copies the definition into `~/Library/Application Support/TownRunners/Stacks/`. Importing never runs a command. **Stack files** opens the local copies for editing or removal. Stop the stack before changing its commands or deleting its file. Changes are picked up while the tab is open. No GitHub runner profile is required for this tab.

Use [stack.example.json](stack.example.json) as a starting point. A stack has an `id`, a display `name`, and an ordered `services` array. Each service needs a unique `id`, a `name`, and one of the following.

- **Foreground process** — provide a single-line `command` and a working `directory`. Relative directories resolve against the imported file. The command runs in its own tmux session. Use your usual development command or a wrapper that sets up the environment and launches the watcher. Keep secrets in local environment files. Set `ports` to an optional list of local HTTP ports. The app checks that the listening processes belong to the session before enabling localhost links.
- **Existing Docker container** — set `container` to the exact container name, for example `{"id":"db","name":"Database","container":"sample-db"}`. Use the stack-level `dockerContext` to choose a local Unix socket context (defaults to `default`). Only running state is checked for containers. Put database readiness checks in your app launcher if needed. Use dedicated containers because **Stop all** will stop them.

Install the required helpers with Homebrew (`tmux` for commands and Docker CLI for containers). Use letters, digits, underscores and dashes for IDs. Declare dependencies before their consumers and reference their IDs with `requires`. Starting a service brings up its dependencies. Stopping the stack reverses the order. The app sends Ctrl-C to the matching tmux pane and never deletes containers or volumes. It leaves unrelated sessions untouched. An optional `session` can adopt an existing single-pane session when its starting directory and command match.

Use **Start stack** or **Stop stack** on a card to manage its services together. With multiple stacks, **Start all** and **Stop all** appear above the list. If one stack fails, the others still run their requested action.

Stack controls are manual. Runner presets, smart wake and auto-sleep never change them. Stack totals combine local command process trees with their Docker containers. The Containers tab totals only the containers in each visible group. RAM uses host resident memory for processes and VMs, and Docker’s reported usage for containers. CPU percentages are per core and can exceed 100%. A dash means a sample is unavailable. **Partial** means at least one running service is missing from the total. Shared memory may be counted more than once. Quitting the app leaves stacks running.

## Runner setup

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

Run `swift test -c release` for simulated operations. Set `TOWN_RUNNERS_LOCAL=1` to include live read-only checks. Set `TOWN_STACKS_LOCAL=1` to inspect local stacks and exercise a disposable HTTP server on a separate tmux socket. The build script uses an available Apple Development identity or ad hoc signing. Set `CODE_SIGN_IDENTITY` to choose an identity. The installed bundle and signing material stay outside Git.

The parser and file watcher in Sources/Limac are from [Limac](https://github.com/ahmetb/limac/tree/f7b88236b58c5ec2cccdcd850454fdb68c0658ce/Sources/Limac). See [Limac-LICENSE](Limac-LICENSE) for the MIT notice.
