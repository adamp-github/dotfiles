# Proton Pass as the SSH agent on Omarchy: setup guide for an agent

You are setting up an Omarchy (Arch Linux + Hyprland, UWSM session) machine so that `ssh` gets its private keys from a Proton Pass vault via the Proton Pass CLI's built-in SSH agent, instead of from key files on disk.

Follow the steps in order. Each one has a **check** you can run first, so you can skip steps that are already done. Steps marked **HUMAN** need the user at the keyboard (browser login, passphrase prompts). Do not try to automate them. Tell the user exactly what to type, and suggest they prefix it with `! ` so it runs in your session and you see the output.

Tested with Proton Pass CLI 2.8.1 on Omarchy (December 2026). If a command or flag differs, trust `pass-cli <subcommand> --help` over this guide.

## End state

- `pass-cli` is installed and logged in.
- The user's SSH private keys are stored as SSH key items in a dedicated Pass vault (this guide calls it `SSH`).
- A systemd user service, `proton-pass-ssh-agent.service`, runs `pass-cli ssh-agent start` at login and serves those keys on `$XDG_RUNTIME_DIR/proton-pass-agent.sock`.
- `SSH_AUTH_SOCK` points at that socket for the whole desktop session, via `~/.config/uwsm/env.d/`.
- `ssh-add -l` lists the keys, and `ssh <host>` logs in without asking for a key passphrase.

## Rules

- Never print, copy or move private key contents anywhere except into `pass-cli`'s import command. Don't paste key material into chat, files or logs.
- Don't delete any `~/.ssh/id_*` file. Removing the on-disk private key is the user's decision, made later. Never delete the `.pub` files (see step 8).
- Don't edit anything under `/usr/share/omarchy/`. User config goes in `~/.config/`.
- Don't put vault IDs, account emails or other account details into files you create. Refer to the vault by name.

## 0. Survey the machine

```bash
command -v pass-cli && pass-cli --version
pass-cli info 2>&1 | head -3          # errors with "requires an authenticated client" if not logged in
ls -la ~/.ssh/
echo "SSH_AUTH_SOCK=$SSH_AUTH_SOCK"
systemctl --user list-units --all | grep -iE 'ssh|gcr|gpg-agent'
ls ~/.config/uwsm/env.d/ 2>/dev/null; grep -rn SSH_AUTH_SOCK ~/.bashrc ~/.config/uwsm ~/.config/hypr 2>/dev/null
grep -nE '^\s*(Host|IdentityFile|IdentitiesOnly|IdentityAgent)' ~/.ssh/config 2>/dev/null
```

Note:
- Which private keys exist (`~/.ssh/id_*` without `.pub`), and whether each has a passphrase:
  `ssh-keygen -y -P '' -f ~/.ssh/id_ed25519 >/dev/null 2>&1 && echo none || echo has-passphrase`
- Whether something else already sets `SSH_AUTH_SOCK` (gcr-ssh-agent, gpg-agent, ssh-agent service, a line in `~/.bashrc`). If so, tell the user. Two sources fighting over `SSH_AUTH_SOCK` is the most likely way this setup breaks. Don't disable the other agent without the user's go-ahead.
- Any `IdentityAgent` lines in `~/.ssh/config`. These override `SSH_AUTH_SOCK` for those hosts.

## 1. Install the CLI

**Check:** `command -v pass-cli`

```bash
yay -S --needed proton-pass-cli-bin
```

Use `proton-pass-cli-bin`, which repackages Proton's prebuilt release, not a package that builds from source. This needs a terminal for the sudo prompt. If you can't answer prompts, give the line to the user as **HUMAN**.

Separately, if the user also wants the Proton Pass desktop app, install `proton-pass-bin`. The source-built `proton-pass` AUR package failed to build in December 2026 (pnpm workspace error over `@proton/oxfmt-config`). If someone already tried it, its build-only dependencies may be left behind as orphans: check `pacman -Qdtq`, and offer to remove them (`sudo pacman -Rns <orphans>`). Don't remove them without asking.

## 2. Log in (HUMAN)

**Check:** `pass-cli info` shows a username without an error.

```
! pass-cli login
```

It opens a browser login. Wait for the user to confirm, then run the check again.

## 3. Create or choose the SSH vault

**Check:** `pass-cli vault list` and look for a vault named `SSH`.

If it's missing:

```bash
pass-cli vault create --name SSH
```

If the user wants a different vault name, use it everywhere this guide says `SSH`.

**Always pass `--vault-name SSH` explicitly** in steps 4, 5 and 6. Without it, the import and debug commands did not work when this was first set up.

## 4. Import each key (HUMAN if it has a passphrase)

**Check:** `pass-cli ssh-agent debug --vault-name SSH` and see whether the key is already listed and usable.

For each private key, e.g. `~/.ssh/id_ed25519`:

```
! pass-cli item create ssh-key import --from-private-key ~/.ssh/id_ed25519 --title "id_ed25519 ($(hostname))" --vault-name SSH --password
```

- `--password` means "this key has a passphrase". It prompts for the passphrase, so the user has to run it. Leave the flag out for keys without a passphrase. Without the prompt, you can run it yourself.
- Give each item a title that says which machine it came from.
- If the user would rather create a new key than import one, use `pass-cli item create ssh-key generate --help` and add its public key to the servers yourself.

## 5. Check the agent can use the keys

```bash
pass-cli ssh-agent debug --vault-name SSH
```

Every imported key should be reported as usable. If one isn't, fix that before going on. The output says why.

## 6. Install the agent service

**Check:** `systemctl --user is-active proton-pass-ssh-agent.service`

```bash
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/proton-pass-ssh-agent.service <<'EOF'
[Unit]
Description=Proton Pass SSH agent (keys from the SSH vault)

[Service]
ExecStart=/usr/bin/pass-cli ssh-agent start --vault-name SSH --socket-path %t/proton-pass-agent.sock
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload
systemctl --user enable --now proton-pass-ssh-agent.service
sleep 3
systemctl --user status proton-pass-ssh-agent.service --no-pager | tail -5
```

The log should end with `Loaded N SSH key(s) successfully` and `SSH agent started successfully!`.

Notes:
- `%t` is `$XDG_RUNTIME_DIR` (`/run/user/<uid>`).
- Run it in the foreground with `ssh-agent start` under systemd. Don't use `ssh-agent daemon start`, which forks and manages its own PID file, so systemd can't supervise it.
- The agent checks the vault for new keys every 30 seconds (`--refresh-interval`), so adding keys later doesn't need a restart.
- Optional: `--create-new-identities SSH` makes `ssh-add <keyfile>` save that key into the vault. Add it only if the user asks.

## 7. Point the session at the agent

**Check:** `cat ~/.config/uwsm/env.d/*proton* 2>/dev/null`

```bash
mkdir -p ~/.config/uwsm/env.d
cat > ~/.config/uwsm/env.d/30-proton-pass-ssh <<'EOF'
# Point ssh at the Proton Pass SSH agent (proton-pass-ssh-agent.service).
# To undo: move this file out of env.d and log in again.
export SSH_AUTH_SOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/proton-pass-agent.sock"
EOF
sh -n ~/.config/uwsm/env.d/30-proton-pass-ssh && echo syntax ok
```

The files in `env.d` are sourced before the desktop starts. A syntax error there sends the user back to the login screen, so always run the `sh -n` check. The change applies at the **next login**. Tell the user to log out and back in.

If step 0 found another line setting `SSH_AUTH_SOCK` (in `~/.bashrc` or another `env.d` file), the last one to run wins. Ask the user which to keep.

## 8. Verify

Before the user logs in again, set the variable in the command itself:

```bash
export SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/proton-pass-agent.sock
ssh-add -l                                   # lists the vault's keys
for k in ~/.ssh/id_*.pub; do ssh-keygen -lf "$k"; done   # fingerprints should match the lines above
```

Then test a real host without prompts. Pick one from `~/.ssh/config`, or ask the user for one. `true` runs nothing meaningful on the server:

```bash
timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=8 <host> true && echo OK
```

`BatchMode=yes` makes ssh fail rather than prompt, so a pass proves the key came from the agent. A warning about post-quantum key exchange comes from the server's sshd version and is unrelated.

**Hosts with `IdentitiesOnly yes`:** if `~/.ssh/config` has `IdentityFile ~/.ssh/id_x` plus `IdentitiesOnly yes`, ssh uses the agent key that matches `~/.ssh/id_x.pub`. The `.pub` file has to stay on disk, even if the private key is later removed.

After the user logs in again, check with no override: `echo $SSH_AUTH_SOCK && ssh-add -l`.

## 9. Report back to the user

Tell them:
- Which keys are in the vault and the agent, by fingerprint and title (never key contents).
- The two files you created and how to undo each: `systemctl --user disable --now proton-pass-ssh-agent` and remove the unit file; move the `env.d` file out and log in again.
- That they need to log out and back in.
- That `pass-cli logout` stops the agent from loading keys. After logging in again, run `systemctl --user restart proton-pass-ssh-agent`.
- That deleting the on-disk private keys is optional, their decision, and best done only after SSH via Pass has worked for a while, with a backup kept. Keep the `.pub` files either way.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `requires an authenticated client` | Not logged in. Run `pass-cli login` (HUMAN), then restart the service. |
| Service is active but `ssh-add -l` says "Could not open a connection" | `SSH_AUTH_SOCK` isn't set in this shell, or points elsewhere. Run `echo $SSH_AUTH_SOCK`, and check that `/run/user/$(id -u)/proton-pass-agent.sock` exists. |
| `ssh-add -l` says "The agent has no identities" | Wrong vault name, or the key items aren't usable. Run `pass-cli ssh-agent debug --vault-name SSH`. |
| Works in one terminal but not in apps | The session hasn't picked up `env.d`. Log out and back in. |
| A different agent's socket keeps winning | Another source sets `SSH_AUTH_SOCK` (gcr, gpg-agent, `~/.bashrc`). See step 0 and ask the user. |
| Service logs show it restarting over and over | `journalctl --user -u proton-pass-ssh-agent -n 50`. Usually the login has expired or the vault name is wrong. |

## Optional: Proton Pass bar button

If the user also wants a bar button that opens the Proton Pass desktop app (`proton-pass-bin`), build it with the `omarchy-make-plugin` skill. Focus the existing window by exact class (`hyprctl clients -j | jq '.[] | select(.class == "proton-pass")'`), not by `omarchy-launch-or-focus 'Proton Pass'`. That helper also matches window titles, so a browser tab titled "Proton Pass" steals the focus.
