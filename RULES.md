# Skip rules

A skip rule tells Tuckaway what to leave alone. It is one small JSON file, so you can share it with anyone.
Rules can only skip. They can't move files or run anything.

```json
{
  "version": 1,
  "name": "Photo projects",
  "description": "Lightroom and Capture One work folders.",
  "foldersNamed": ["*.lrdata", "Capture One"],
  "foldersContaining": ["*.lrcat", "*.cosessiondb"],
  "filesNamed": ["*.psd"]
}
```

| Field | Needed | What it skips |
|---|---|---|
| `version` | yes | Always `1` |
| `name` | yes | The name shown in Settings |
| `description` | no | One line about the rule |
| `foldersNamed` | at least one of these three | Folders with one of these names or [paths](#paths) |
| `foldersContaining` | | Folders with one of these names directly inside, hidden ones too |
| `filesNamed` | | Loose files with one of these names or paths |

## How matching works

- A skipped folder is left exactly as it is, all the way down. Nothing moves in or out.
- One match in any rule that is on is enough. Order doesn't matter.
- Names match whole, and upper and lower case are the same. `*` is any text and `?` is any one character.
  A name matches at any depth.
- In the folder you watch, and in folders Tuckaway files things into, only hidden names such as `.git` count for
  `foldersContaining`. A loose `package.json` in Downloads doesn't stop Downloads from being sorted.
- Hidden folders and the insides of apps are always skipped.
- A folder that is still changing, such as a project being copied, waits until it settles (up to 10 minutes).
- One rule can hold up to 200 names.

## Paths

A name with a slash is a path, as in a `.gitignore`. It starts at the folder you watch.

| Path | What it matches |
|---|---|
| `Work/Clients` | Only that one |
| `/Work` | `Work` at the top, but not `Old/Work` |
| `Work/*/drafts` | `drafts` one folder down, such as `Work/Acme/drafts` |
| `Work/**/drafts` | `drafts` at any depth inside `Work` |
| `Invoices/**/*.pdf` | In `filesNamed`: every PDF inside `Invoices` |

- `foldersContaining` takes names only.
- `!` exceptions don't exist. One match is always enough to skip.
- Tuckaway 1.1 and older can't read a rule with a path in it.

## Use a rule

In Settings → Skip Rules, choose **New Rule…** to make one or **Import…** to add a file. To share yours, choose
**Show in Finder** on its ⓘ page and send the file.

A rule covers every folder you watch. To limit it, choose the folders under **Use In** on its ⓘ page. That choice stays on your
Mac and isn't part of the file.

If you sort with OpenRouter, you can also describe what to leave alone in **New Rule…** and let AI fill in the names. Only your
description is sent. Check the names before you save.

To skip a single folder, put an empty file named `.tuckawayskip` in it.

If a rule that is on can't be read, Tuckaway stops sorting the folders it covers until you fix it, turn it off or delete it.

## Add a built-in rule

Add a `.json` file to `Tuckaway/Rules` and run `Checks/run.sh`, which checks every rule there.
