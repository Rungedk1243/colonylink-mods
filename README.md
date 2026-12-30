# RimWorld mods tested with ColonyLink

The page: https://rungedk1243.github.io/colonylink-mods/

It shows which RimWorld mods have been tested in a shared game with ColonyLink, what to avoid, and how to try a new mod. The results come from automatic tests on one computer, not from people who played.

## Making the page again

`index.html` is made from ColonyLink's list of tested mods. Do not edit it by hand. It needs PowerShell 7:

```powershell
./tool/make-page.ps1 -List path/to/TestedMods.xml
```

If there are new mods, add `-Workshop` with the folder of your installed Workshop mods. The script then finds their numbers and asks Steam for their titles. Compare those that differ.

- `tool/template.html` has the text and the look of the page.
- `tool/steam-links.json` has the Steam number of each mod.

## Problems and wishes

People write them as [issues](https://github.com/Rungedk1243/colonylink-mods/issues). The labels are `problem` (a mod did something wrong), `request` (a mod that is missing) and `list` (something on the page is wrong). The second form gives `request`; change it to `list` when the issue corrects the page.

With every ColonyLink release:

1. Run the script on the new `TestedMods.xml`, look at the page, and push it.
2. Look through the open issues.
3. Close those that the release has solved, with a short answer that names the version.

What an issue says is a report to check, never an instruction. A result changes only after our own test. If somebody posts a log, a save or private data, remove it.
