<div align="center">

<img src="docs/icon.png" width="128" alt="Tuckaway app icon">

# Tuckaway

**Your Mac's messy folders, sorted for you.**

[Download for Mac](https://github.com/Kawixh/tuckaway-mac/releases/latest) · [How to install](#install-it) · [Questions](#questions)

</div>

You know that Downloads folder with 900 things in it? Tuckaway puts the photos with the photos, the PDFs with the PDFs, and the installers you forgot to delete in one place where you can finally delete them.

It lives in your menu bar, at the top right of your screen. When a new file lands in a folder you picked, Tuckaway puts it in the right place. It only touches the folders you pick.

## See it before it happens

When you add a folder, Tuckaway shows you a list of what would move and where. Nothing moves until you say yes.

<table><tr><td>
<img src="docs/preview.png" width="460" alt="A preview for a Downloads folder. Seven files would go into folders such as Documents, Images and Installers.">
</td></tr></table>

After you click **Add Folder**, it sorts what's there and keeps sorting new files as they arrive.

## Where things go

| Folder | What ends up in it |
|---|---|
| Images | Photos, screenshots, drawings |
| Videos | Movies, screen recordings |
| Audio | Music, voice notes |
| Documents | PDFs, Word files, spreadsheets, notes |
| Archives | Zip files |
| Installers | The .dmg and .pkg files you install apps from |
| Code | Scripts and source code |
| Other | Anything it doesn't recognize |

Tuckaway makes these folders inside the folder you picked. Your files stay on your Mac, close to where they were.

## Install it

You need macOS 15 or later.

1. [Download the latest version](https://github.com/Kawixh/tuckaway-mac/releases/latest). Pick the file that ends in `.dmg`.
2. Open it and drag Tuckaway into **Applications**.
3. Open Tuckaway. The first time, your Mac will say it can't check the app. See below.

**Why the warning?** Apple checks apps from developers who pay for its yearly program, and Tuckaway isn't in it yet. If you're happy to go ahead, open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. The code is all here if you, or a friend who codes, want to look first.

After that, Tuckaway updates itself. You can turn that off in **Settings → About**.

## Set it up

1. Click the tray icon in your menu bar and choose **Settings…**
2. Click **+** at the bottom left and pick a folder. Downloads is a good first one.
3. Look over the preview, then click **Add Folder**.

Start with **Top level only**. It sorts the loose files and leaves the folders inside alone. **Include subfolders** goes into every folder inside too, so read that preview carefully before you say yes.

## Tell it what to leave alone

Some folders should never be touched. Code projects and Xcode projects are skipped from the start.

For anything else, open **Settings → Skip Rules** and click **New Rule…**

<table><tr><td>
<img src="docs/rule.png" width="420" alt="A skip rule called Video projects, with a list of folder and file names to leave alone.">
</td></tr></table>

- Type a name, like `Taxes`, to skip every folder called that.
- Type `*.psd` to skip every Photoshop file. The `*` means "anything".
- Type `Work/Clients` to skip that one folder and no other.
- Use a rule everywhere, or only in some of your folders.

If you use Terminal, there's a shortcut. Put an empty file named `.tuckawayskip` in a folder and Tuckaway will leave that folder alone.

There's more in the [skip rules guide](RULES.md), including how to share a rule with someone.

## Let AI name the folders

This part is optional, and it's off until you turn it on. Instead of putting every PDF in Documents, AI can work out what a file is about and make folders like Invoices, Travel or Recipes.

You choose where the AI runs:

| | Apple Intelligence | OpenRouter |
|---|---|---|
| Where it runs | On your Mac | On the internet |
| Cost | Free | You pay OpenRouter for what you use. Some models are free. |
| What leaves your Mac | Nothing | File names. Also the start of PDFs and text files, but only if you allow it for that folder. |
| What you need | macOS 26 and a Mac that supports it | An OpenRouter account |

With OpenRouter, AI can also write skip rules. Describe what to leave alone, such as "my Final Cut projects", and check the names it fills in before you save.

AI gets things wrong sometimes. The preview is there for that.

## Your privacy

- There's no Tuckaway account, no ads and no tracking.
- Without AI, nothing about your files leaves your Mac.
- Tuckaway goes online to check for updates, and to talk to OpenRouter if you use it.
- It keeps a small log on your Mac to help fix problems. The log leaves out file names and what's in your files. You can turn it off in **Settings → Developer**.

## Questions

**Can it delete my files?**
No. It moves files, and it never replaces one with another. If two files have the same name, the second becomes `Photo 2.jpg`.

**Is there an undo button?**
Not yet. **Recently Moved** in the menu shows the last 10 files, and clicking one shows you where it is. If a folder really matters to you, back it up before you add it.

**Does it start when I turn on my Mac?**
Not by itself. Add Tuckaway in **System Settings → General → Login Items** and it will.

**How do I stop it?**
Open the folder in Settings and click **Stop Watching**. Your files stay where they are. To stop everything, choose **Quit Tuckaway** from the menu.

**It moved something it shouldn't have.**
Sorry about that. Add a skip rule for it first, then move it back. The other way round, Tuckaway would just move it again. If you think it's a bug, [tell us about it](https://github.com/Kawixh/tuckaway-mac/issues).

## For developers

Tuckaway is written in Swift and SwiftUI. Its only dependency is [Sparkle](https://sparkle-project.org), which handles updates.

Open `Tuckaway.xcodeproj` in Xcode, or build it from the terminal:

```sh
xcodebuild -project Tuckaway.xcodeproj -scheme Tuckaway -configuration Debug \
  -derivedDataPath build PRODUCT_BUNDLE_IDENTIFIER=local.tuckaway.test build
Checks/run.sh
```

Keep the test bundle identifier. Without it, your build shares settings with the installed app and starts sorting your real folders when it opens.

To add a skip rule for everyone, put a file in `Tuckaway/Rules`. The [guide](RULES.md) shows the format.

## License

Tuckaway is free to use, change and share under the [MIT License](LICENSE).
