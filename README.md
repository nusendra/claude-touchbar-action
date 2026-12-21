# claude-touchbar-action

Answer Claude Code's permission prompts and questions from your MacBook's Touch Bar, without switching back to the terminal.

When Claude Code asks to run a command, the Touch Bar shows **Deny** and **Allow**:

![Touch Bar showing Deny and Allow buttons for a Bash command](docs/touchbar-permission.png)

When Claude asks you a question, each option gets its own button:

![Touch Bar showing PostgreSQL, SQLite and MySQL as buttons](docs/touchbar-question.png)

The terminal dialog stays up the whole time. Answer in whichever place is closer, and the other one clears itself.

## Requirements

- A MacBook Pro with a Touch Bar. Tested on macOS 27.0.1.
- Xcode, for the Swift compiler.
- Claude Code. Tested with 2.1.354.
- The Rex terminal. The helper presses keys in your pane with `rex send-key`, so other terminals are not supported yet.

## Install

Build the helper. `build.sh` compiles it and copies it to `~/.local/bin/touchbar-approve`:

```sh
git clone https://github.com/nusendra/claude-touchbar-action.git
cd claude-touchbar-action
./build.sh
```

Then add two hooks to `~/.claude/settings.json`. If you already have a `hooks` block, add these entries to it instead of replacing it:

```json
{
  "hooks": {
    "PermissionRequest": [
      {
        "hooks": [
          { "type": "command", "command": "~/.local/bin/touchbar-approve", "timeout": 10 }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "AskUserQuestion",
        "hooks": [
          { "type": "command", "command": "~/.local/bin/touchbar-approve", "timeout": 10 }
        ]
      }
    ]
  }
}
```

If `~` does not expand in your setup, write the full path, for example `/Users/you/.local/bin/touchbar-approve`.

Start a new Claude Code session. Hooks are read when a session starts, so sessions that are already open will not pick them up.

## Try it

```sh
claude --permission-mode default
```

Ask Claude to run a shell command it has not been allowed yet, switch to another app, and tap **Allow** on the Touch Bar. Then ask it to "ask me a multiple-choice question" and tap an option.

In auto mode most prompts are approved without asking, so the Touch Bar will appear less often there.

## How it works

1. Claude Code runs the hook before it shows a permission dialog (`PermissionRequest`) or a question (`PreToolUse` on `AskUserQuestion`).
2. The hook starts a detached copy of itself and returns at once with no output. Because it makes no decision, Claude Code shows its normal terminal dialog.
3. The detached copy waits for the dialog to appear in your Rex pane (it reads the screen with `rex capture` and looks for the `esc to cancel` footer), then puts the buttons on the Touch Bar.
4. When you tap, it presses the key you would have pressed in the terminal:

   | Tap | Key sent |
   | --- | --- |
   | Allow | `1` |
   | Deny | `Esc` |
   | Question option *n* | `n` |
   | Last answer of a multi-question prompt | `1` again, for "Submit answers" |

5. It checks the screen once a second. When the dialog is gone, because you answered in the terminal or the session ended, it clears the Touch Bar and exits. It also gives up after 10 minutes.

Showing buttons while another app is in front needs a private AppKit call, `presentSystemModalTouchBar`. [MTMR](https://github.com/Toxblh/MTMR) and [Pock](https://github.com/pock/pock) use the same call. A future macOS update could remove it; if that happens the helper exits quietly and Claude Code keeps working as before.

## Limitations

- **Rex only.** Outside a Rex pane (no `REX_BLOCK` in the environment) the hook does nothing.
- **One prompt on the Touch Bar at a time.** With several sessions waiting, the newest prompt covers the older one.
- **Multi-select questions** take a single tap, so you get one option. Pick more in the terminal.
- **Don't mix within one question set.** If you answer some questions in the terminal and the rest on the Touch Bar, the helper can lose track of which question is current.
- **"Type something else"** is not offered on the Touch Bar.
- **Long option lists** run off the right edge of the Touch Bar.
- **The ✕ button** on the left only hides the Touch Bar buttons. The terminal prompt stays open.

## Troubleshooting

**`error: tool 'swiftc' not found` while building.** A Nix shell or another tool may have set `SDKROOT` or `DEVELOPER_DIR`. `build.sh` already unsets them and points at `/Applications/Xcode.app`. If Xcode lives somewhere else, edit that path in `build.sh`.

**Nothing appears on the Touch Bar.** Check that you are in a Rex pane (`echo $REX_BLOCK` should print a block id) and that the session was started after you edited `settings.json`. You can also run the helper by hand while a Claude dialog is open in that pane:

```sh
TOUCHBAR_APPROVE_PAYLOAD='{"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"echo hi"}}' \
  ~/.local/bin/touchbar-approve --bar
```

## Uninstall

Remove the two hook entries from `~/.claude/settings.json`, then delete the binary:

```sh
rm ~/.local/bin/touchbar-approve
```
