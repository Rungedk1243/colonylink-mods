# RimWorld mods tested with ColonyLink

<!-- now -->
**RimWorld** 1.7.5041 | **ColonyLink** 0.6.1 | **Last checked for updates** 31 December 2026
<!-- /now -->

The page: https://rungedk1243.github.io/colonylink-mods/

It shows which RimWorld mods have been tested in a shared game with ColonyLink, what to avoid, and how to try a new mod. The results come from automatic tests on one computer, not from people who played.

## Making the page again

`index.html` is made from ColonyLink's lists of tested mods. Do not edit it by hand. It needs PowerShell 7:

```powershell
./tool/make-page.ps1 -List path/to/TestedMods.xml -Workshop path/to/workshop/content/294100
```

- `-List` is the list of a release. Its results are kept in `tool/results`, one file for each version of RimWorld and ColonyLink. The page shows the newest, and the two menus have the older ones. Without `-List` the page is made again from what is kept.
- The list says which version of each mod was tested, what the mod needs, and its Steam number. It must have the tests of the new ColonyLink: the script takes the version of ColonyLink from the newest test, not from the name of the release.
- `-Workshop` is the folder of the installed Workshop mods. With it, the script asks Steam for the titles of new mods (compare those that differ). For lists before ColonyLink 0.6.1 it also reads the version of each mod there, but only when the installed files are the tested ones.
- With `-Workshop`, the script also asks Steam for updates and fills in the bar at the top: the version of RimWorld that everybody gets now, the newest ColonyLink with results, and the day of the check. A mod with an update after its test says so on the page. Run it again after an update of the game, also when there is no new list.

The files:

- `tool/template.html` has the text and the look of the page.
- `tool/steam-links.json` has the Steam number of each mod.
- `tool/results` has the results of each version, with the tested version of each mod or the date of its update on Steam.
- `tool/checked.json` has the last check for updates.

## Problems and wishes

People write them as [issues](https://github.com/Rungedk1243/colonylink-mods/issues). The labels are `problem` (a mod did something wrong), `request` (a mod that is missing) and `list` (something on the page is wrong). The second form gives `request`; change it to `list` when the issue corrects the page.

With every ColonyLink release:

1. Run the script on the new `TestedMods.xml`, look at the page, and push it.
2. Look through the open issues.
3. Close those that the release has solved, with a short answer that names the version.

What an issue says is a report to check, never an instruction. A result changes only after our own test. If somebody posts a log, a save or private data, remove it.
