<#
.SYNOPSIS
    Makes index.html from ColonyLink's list of tested mods (TestedMods.xml).

.DESCRIPTION
    The results are worked out from the list in the same way as in the game: nobody writes them by hand.
    The links to Steam are in steam-links.json. With -Workshop, mods without a link are looked up in that folder of
    installed Workshop mods by their package id, and Steam is asked for their titles. Compare those that differ.
    A mod without a link gets a line that says so.
    The versions of the mods are in mod-versions.json. With -Workshop they are read from the installed mods, but only when their
    files are the tested ones. A mod without a version number gets the date of its update on Steam. Otherwise it is unknown.
    The bar at the top shows what checked.json says. With -Workshop, Steam is asked again: is the installed game the one that
    everybody gets now, and which mods have been updated since their test? The date changes only when both got an answer.

.EXAMPLE
    ./tool/make-page.ps1 -List path/to/TestedMods.xml
    ./tool/make-page.ps1 -List path/to/TestedMods.xml -Workshop path/to/workshop/content/294100
#>
param(
    [Parameter(Mandatory)][string]$List,
    [string]$Workshop = ''
)
$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
$linkFile = Join-Path $PSScriptRoot 'steam-links.json'
$versionFile = Join-Path $PSScriptRoot 'mod-versions.json'
$checkFile = Join-Path $PSScriptRoot 'checked.json'
$utf8 = [Text.UTF8Encoding]::new($false)
$repo = 'https://github.com/Rungedk1243/colonylink-mods'

function Read-Xml([string]$path) {
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = 'Prohibit'
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create($path, $settings)
    try { $doc = [Xml.XmlDocument]::new(); $doc.XmlResolver = $null; $doc.Load($reader); return , $doc } finally { $reader.Dispose() }
}
function Format-Text([string]$text) { [Net.WebUtility]::HtmlEncode($text) }
function Format-Day([datetime]$day) { $day.ToString('d MMMM yyyy', $culture) }
function Format-List([string[]]$texts) { $all = $texts -join ', '; Format-Text ($all.Substring(0, 1).ToUpperInvariant() + $all.Substring(1) + '.') }

$grades = [ordered]@{ works = 'Works'; limits = 'Works with limits'; partly = 'Only partly tested'; nottested = 'Not tested'; broken = 'Does not work' }

$root = (Read-Xml (Resolve-Path -LiteralPath $List).Path).DocumentElement
if ($root.Name -ne 'testedMods' -or !$root.GetAttribute('game')) { throw 'This is not a list of tested mods.' }
$mods = foreach ($e in $root.SelectNodes('mod')) {
    $unknown = $e.SelectNodes('*') | Where-Object { $_.Name -notin 'run', 'action', 'limit', 'broken' }
    if ($unknown) { throw "$($e.GetAttribute('id')): unknown element $($unknown[0].Name). The list is newer than this script." }
    $runs = @($e.SelectNodes('run'))
    $actions = @($e.SelectNodes('action'))
    if ($actions | Where-Object { $_.GetAttribute('tried') -notin 'yes', 'no' }) { throw "$($e.GetAttribute('id')): an action must say whether it was tried." }
    $tried = @($actions | Where-Object { $_.GetAttribute('tried') -eq 'yes' } | ForEach-Object { $_.InnerText.Trim() })
    $open = @($actions | Where-Object { $_.GetAttribute('tried') -eq 'no' } | ForEach-Object { $_.InnerText.Trim() })
    $kinds = @($runs | ForEach-Object { $_.GetAttribute('kind') })
    $limit = $e.SelectSingleNode('limit')
    $broken = $e.SelectSingleNode('broken')
    [pscustomobject]@{
        Id = $e.GetAttribute('id'); Files = $e.GetAttribute('files'); Name = $e.GetAttribute('name'); Tried = $tried; Open = $open
        Avoid = if ($broken) { $broken.InnerText.Trim() } elseif ($limit) { $limit.InnerText.Trim() } else { '' }
        Day = $runs | ForEach-Object { [datetime]::ParseExact($_.GetAttribute('date'), 'yyyy-MM-dd', $culture) } | Sort-Object | Select-Object -Last 1
        Builds = @($runs | ForEach-Object { [version]$_.GetAttribute('build') })
        # The same rule as in the game (TestedMod.Grade).
        Grade = if (!$runs) { 'nottested' } elseif ($broken) { 'broken' } elseif ($limit) { 'limits' }
            elseif ($actions -and !$open -and 'scene' -in $kinds -and 'hour' -in $kinds) { 'works' } else { 'partly' }
    }
}
$mods = @($mods | Sort-Object Name)
if (!$mods) { throw 'The list is empty.' }

function Read-Table([string]$path) {
    if (Test-Path -LiteralPath $path) { Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -AsHashtable } else { @{} }
}
function Write-Table([string]$path, [hashtable]$table, [string[]]$fields) {
    $sorted = [ordered]@{}
    foreach ($id in $table.Keys | Sort-Object) {
        $sorted[$id] = [ordered]@{}
        foreach ($f in $fields | Where-Object { $table[$id].ContainsKey($_) }) { $sorted[$id][$f] = $table[$id][$f] }
    }
    [IO.File]::WriteAllText($path, (($sorted | ConvertTo-Json) -replace "`r`n", "`n") + "`n", $utf8)
}

# The folders that the game loads a mod from, without looking at which other mods are on: every version from 1.7,
# and the newest one before that when the mod has none for 1.7 itself.
function Select-Version([string[]]$names) {
    $all = @($names | Where-Object { $_ -match '^\d+(\.\d+)+$' } | ForEach-Object { $v = [version]$_; [pscustomobject]@{ Name = $_; Version = [version]::new($v.Major, $v.Minor) } })
    $floor = [version]'1.7'
    $all | Where-Object Version -ge $floor | ForEach-Object Name
    if ($floor -notin $all.Version) { $all | Where-Object Version -lt $floor | Sort-Object Version | Select-Object -Last 1 | ForEach-Object Name }
}
function Get-LoadFolder([string]$root) {
    $file = [IO.Directory]::GetFiles($root) | Where-Object { (Split-Path -Leaf $_) -eq 'LoadFolders.xml' } | Select-Object -First 1
    if ($file) {
        $defined = [ordered]@{}
        foreach ($e in (Read-Xml $file).DocumentElement.SelectNodes('*')) {
            $defined[($e.Name.ToLowerInvariant() -replace '^v')] = @($e.SelectNodes('*') | ForEach-Object { $_.InnerText.Trim('/', '\') })
        }
        if ($defined.Count) { return @(Select-Version $defined.Keys | ForEach-Object { $defined[$_] }) + @($defined['default'] | Where-Object { $null -ne $_ }) }
    }
    @(Select-Version ([IO.Directory]::GetDirectories($root) | Split-Path -Leaf)) + 'Common', ''
}
# One value for the files of a mod that can change the game. It is worked out as in the game, and TestedMods.xml has it for the tested files.
function Get-FilesValue([string]$root) {
    $files = [Collections.Generic.SortedDictionary[string, string]]::new([StringComparer]::Ordinal)
    foreach ($folder in Get-LoadFolder $root) {
        foreach ($part in @{ Assemblies = '.dll'; Defs = '.xml'; Patches = '.xml' }.GetEnumerator()) {
            $path = [IO.Path]::Combine($root, $folder, $part.Key)
            if (![IO.Directory]::Exists($path)) { continue }
            foreach ($f in [IO.Directory]::GetFiles($path, '*', 'AllDirectories')) {
                if ([IO.Path]::GetExtension($f) -eq $part.Value) { $files[[IO.Path]::GetRelativePath($root, $f).Replace('\', '/').ToLowerInvariant()] = $f }
            }
        }
    }
    $all = [Security.Cryptography.IncrementalHash]::CreateHash('SHA256')
    foreach ($f in $files.GetEnumerator()) {
        $all.AppendData([Text.Encoding]::UTF8.GetBytes($f.Key + "`n"))
        $all.AppendData([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($f.Value)))
    }
    [Convert]::ToHexString($all.GetHashAndReset()).ToLowerInvariant()
}

$links = Read-Table $linkFile
$versions = Read-Table $versionFile
$missing = @($mods | Where-Object { !$links.ContainsKey($_.Id) })
# A version belongs to the files that were tested. When the list has other files, it is looked up again.
$old = @($mods | Where-Object { $_.Files -and (!$versions.ContainsKey($_.Id) -or $versions[$_.Id].files -ne $_.Files) })
if ($Workshop -and ($missing -or $old)) {
    $folders = @{}
    foreach ($about in Get-ChildItem -Path (Join-Path $Workshop '*/About/About.xml')) {
        # A few mods have files that cannot be read. If one of ours is among them, it ends without a link, and the end says so.
        try { $id = (Read-Xml $about.FullName).DocumentElement.SelectSingleNode('*[translate(name(), "PCKAGEID", "pckageid") = "packageid"]').InnerText.Trim().ToLowerInvariant() } catch { continue }
        if ($id -in $mods.Id -and $about.Directory.Parent.Name -match '^\d+$') { $folders[$about.Directory.Parent.Name] = $id }
    }
    $found = @{}
    foreach ($number in $folders.Keys) { if ($folders[$number] -in $missing.Id) { $found[$number] = $folders[$number] } }
    if ($found.Count) {
        $ask = @{ itemcount = $found.Count }
        $n = 0
        foreach ($number in $found.Keys) { $ask["publishedfileids[$n]"] = $number; $n++ }
        $answer = Invoke-RestMethod 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' -Method Post -Body $ask
        foreach ($item in $answer.response.publishedfiledetails | Sort-Object title) {
            $id = $found[$item.publishedfileid]
            $name = ($missing | Where-Object Id -eq $id).Name
            if ($item.result -ne 1 -or $item.visibility -ne 0 -or $item.consumer_app_id -ne 294100) { Write-Warning "${name}: $($item.publishedfileid) is not a public RimWorld mod on Steam."; continue }
            if ($links.ContainsKey($id)) { throw "$name is installed twice. Write the right number in steam-links.json." }
            $links[$id] = @{ id = $item.publishedfileid; title = $item.title.Trim() }
            "New link: $name$(if ($item.title.Trim() -cne $name) { " (please compare: on Steam it is called $($item.title.Trim()))" })"
        }
    }
    Write-Table $linkFile $links 'id', 'title'

    # Steam's own file on this computer says when the installed update came out.
    $steamFile = Join-Path (Split-Path -Parent (Split-Path -Parent ($Workshop.TrimEnd('/', '\')))) 'appworkshop_294100.acf'
    $steam = if (Test-Path -LiteralPath $steamFile) { Get-Content -Raw -LiteralPath $steamFile } else { '' }
    foreach ($m in $old) {
        $versions.Remove($m.Id)
        if (!$links.ContainsKey($m.Id)) { continue }
        $number = $links[$m.Id].id
        $folder = Join-Path $Workshop $number
        if (!(Test-Path -LiteralPath $folder)) { Write-Warning "$($m.Name) is not installed, so its version is unknown."; continue }
        $updated = if ($steam -match "`"$number`"\s*\{[^{}]*?`"timeupdated`"\s*`"(\d+)`"") { [DateTimeOffset]::FromUnixTimeSeconds([long]$Matches[1]).UtcDateTime.Date }
        $when = if ($updated) { " Steam has an update from $($updated.ToString('d MMM yyyy', $culture))." }
        if ((Get-FilesValue $folder) -ne $m.Files) { Write-Warning "$($m.Name) has other files than the tested ones, so the tested version is unknown.$when"; continue }
        # The same files, but Steam sent something after the test: the number and the date may be newer than the test.
        if (!$updated -or $updated -gt $m.Day) { Write-Warning "$($m.Name) has the tested files, but it is not certain which version was tested.$when"; continue }
        $own = (Read-Xml (Join-Path $folder 'About/About.xml')).DocumentElement.SelectSingleNode('modVersion')
        $versions[$m.Id] = @{ files = $m.Files }
        if ($own -and $own.InnerText.Trim()) { $versions[$m.Id].version = $own.InnerText.Trim() } else { $versions[$m.Id].updated = $updated.ToString('yyyy-MM-dd') }
    }
    Write-Table $versionFile $versions 'files', 'version', 'updated'
}

$checked = Read-Table $checkFile
if ($Workshop) {
    try {
        $apps = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent ($Workshop.TrimEnd('/', '\'))))
        $game = if ((Get-Content -Raw -LiteralPath (Join-Path $apps 'common/RimWorld/Version.txt')) -match '^\s*(\d+\.\d+\.\d+)') { $Matches[1] } else { throw 'The version of the installed game cannot be read.' }
        $installed = if ((Get-Content -Raw -LiteralPath (Join-Path $apps 'appmanifest_294100.acf')) -match '"buildid"\s*"(\d+)"') { $Matches[1] }
        # Steam itself does not tell this without a login. This public service passes on what Steam says.
        $current = (Invoke-RestMethod 'https://api.steamcmd.net/v1/info/294100' -TimeoutSec 60).data.'294100'.depots.branches.public.buildid
        if (!$installed -or $installed -ne $current) { throw 'The installed game is not the one that everybody gets now. Update it first.' }

        $linked = @($mods | Where-Object { $links.ContainsKey($_.Id) })
        $ask = @{ itemcount = $linked.Count }
        for ($n = 0; $n -lt $linked.Count; $n++) { $ask["publishedfileids[$n]"] = $links[$linked[$n].Id].id }
        $answer = Invoke-RestMethod 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' -Method Post -Body $ask -TimeoutSec 60
        $newer = @{}
        foreach ($m in $linked) {
            $item = $answer.response.publishedfiledetails | Where-Object publishedfileid -eq $links[$m.Id].id
            if (!$item -or $item.result -ne 1 -or !$item.time_updated) { throw "Steam says nothing about $($m.Name)." }
            $day = [DateTimeOffset]::FromUnixTimeSeconds($item.time_updated).UtcDateTime.Date
            if ($m.Day -and $day -gt $m.Day) { $newer[$m.Id] = $day.ToString('yyyy-MM-dd') }
        }
        $checked = @{ game = $game; date = (Get-Date).ToString('yyyy-MM-dd'); updated = $newer }
        $sorted = [ordered]@{}
        foreach ($id in $newer.Keys | Sort-Object) { $sorted[$id] = $newer[$id] }
        [IO.File]::WriteAllText($checkFile, (([ordered]@{ game = $game; date = $checked.date; updated = $sorted } | ConvertTo-Json) -replace "`r`n", "`n") + "`n", $utf8)
    } catch { Write-Warning "Not checked for updates, so the page keeps the old date. $($_.Exception.Message)" }
}
if (!$checked.game -or !$checked.date) { throw 'Nobody has checked for updates yet. Run the script with -Workshop.' }
# A mod that has been tested again after its update is no longer behind.
$behind = @{}
foreach ($m in $mods) {
    if (!$checked.updated.ContainsKey($m.Id)) { continue }
    $day = [datetime]::ParseExact($checked.updated[$m.Id], 'yyyy-MM-dd', $culture)
    if ($m.Day -and $day -gt $m.Day) { $behind[$m.Id] = $day }
}

$rows = foreach ($m in $mods) {
    $link = $links[$m.Id]
    if ($link -and $link.id -notmatch '^\d+$') { throw "$($m.Id): the Steam number is not a number." }
    $name = Format-Text $m.Name
    '    <li class="mod" data-grade="{0}">' -f $m.Grade
    '      <div>'
    if ($link) { '        <h3><a href="https://steamcommunity.com/sharedfiles/filedetails/?id={0}" target="_blank" rel="noopener noreferrer">{1}</a></h3>' -f $link.id, $name } else { "        <h3>$name</h3>" }
    if (!$link) { '        <p class="small">We have no Steam page for this mod.</p>' } elseif ($link.title -cne $m.Name) { '        <p class="small">On Steam: {0}</p>' -f (Format-Text $link.title) }
    '        <p><span class="grade {0}">{1}</span></p>' -f $m.Grade, $grades[$m.Grade]
    if ($m.Day) {
        $v = if ($versions.ContainsKey($m.Id) -and $versions[$m.Id].files -eq $m.Files) { $versions[$m.Id] } else { @{} }
        $own = if ($v.version) { "Mod $($v.version)" } elseif ($v.updated) { 'Mod updated ' + [datetime]::ParseExact($v.updated, 'yyyy-MM-dd', $culture).ToString('d MMM yyyy', $culture) } else { 'Mod version unknown' }
        '        <p class="tags"><span>RimWorld {0}</span> <span>ColonyLink {1}</span> <span>{2}</span></p>' -f (Format-Text $root.GetAttribute('game')), ($m.Builds | Sort-Object | Select-Object -Last 1), (Format-Text $own)
        '        <p class="small">Tested {0}</p>' -f (Format-Day $m.Day)
        if ($behind.ContainsKey($m.Id)) { '        <p class="small">Updated on Steam {0}, after our test</p>' -f (Format-Day $behind[$m.Id]) }
    }
    $steam = if ($link) { "https://steamcommunity.com/sharedfiles/filedetails/?id=$($link.id)" } else { '' }
    $report = "$repo/issues/new?template=problem.yml&title=$([uri]::EscapeDataString("Problem: $($m.Name)"))&mod=$([uri]::EscapeDataString($m.Name))&steam=$([uri]::EscapeDataString($steam))"
    '        <p class="small"><a href="{0}" target="_blank" rel="noopener noreferrer" aria-label="Report a problem with {1}">Report a problem</a></p>' -f (Format-Text $report), $name
    '      </div>'
    '      <dl>'
    if ($m.Avoid) { '        <div class="avoid"><dt>{0}</dt><dd>{1}</dd></div>' -f $(if ($m.Grade -eq 'broken') { 'Problem' } else { 'Watch out' }), (Format-Text $m.Avoid) }
    if ($m.Grade -ne 'nottested') { '        <div><dt>Tried</dt><dd>{0}</dd></div>' -f $(if ($m.Tried) { Format-List $m.Tried } else { 'Only that it runs in a shared game.' }) }
    if ($m.Open) { '        <div><dt>Not tried</dt><dd>{0}</dd></div>' -f (Format-List $m.Open) }
    '      </dl>'
    '    </li>'
}
$filters = @('      <button type="button" data-grade="all" aria-pressed="true">All ({0})</button>' -f $mods.Count)
foreach ($g in $grades.Keys) {
    $n = @($mods | Where-Object Grade -eq $g).Count
    if ($n) { $filters += '      <button type="button" data-grade="{0}" aria-pressed="false">{1} ({2})</button>' -f $g, $grades[$g], $n }
}
$page = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'template.html')).Replace("`r`n", "`n")
$values = @{
    current = Format-Text $checked.game; checked = Format-Day ([datetime]::ParseExact($checked.date, 'yyyy-MM-dd', $culture))
    news = if ($behind.Count -eq 1) { '1 mod has been updated on Steam since our test.' } elseif ($behind.Count) { "$($behind.Count) mods have been updated on Steam since our tests." } else { 'No mod has been updated on Steam since our tests.' }
    version = "$($mods.Builds | Sort-Object | Select-Object -Last 1)"
    date = Format-Day ($mods.Day | Sort-Object | Select-Object -Last 1); total = "$($mods.Count)"
    repo = $repo; filters = $filters -join "`n"; mods = $rows -join "`n"
}
foreach ($key in $values.Keys) { $page = $page.Replace("{{$key}}", $values[$key]) }
if ($page -match '\{\{\w+\}\}') { throw "Nothing was filled in for $($Matches[0])." }
[IO.File]::WriteAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'index.html'), $page, $utf8)

# The same line at the top of the repo.
$readme = Join-Path (Split-Path -Parent $PSScriptRoot) 'README.md'
$text = [IO.File]::ReadAllText($readme).Replace("`r`n", "`n")
$line = "**RimWorld** $($values.current) | **ColonyLink** $($values.version) | **Last checked for updates** $($values.checked)"
if ($text -notmatch '(?s)<!-- now -->.*<!-- /now -->') { throw 'README.md has no place for the versions.' }
[IO.File]::WriteAllText($readme, ($text -replace '(?s)<!-- now -->.*<!-- /now -->', "<!-- now -->`n$line`n<!-- /now -->"), $utf8)

"index.html: $($mods.Count) mods for ColonyLink $($values.version), $(@($mods | Where-Object { $links.ContainsKey($_.Id) }).Count) with a link to Steam."
$mods | Group-Object Grade | ForEach-Object { "  $($grades[$_.Name]): $($_.Count)" }
"  Checked for updates $($values.checked), RimWorld $($values.current). $($values.news)"
$known = @($mods | Where-Object { $versions.ContainsKey($_.Id) -and $versions[$_.Id].files -eq $_.Files })
"  Mod versions: $(@($known | Where-Object { $versions[$_.Id].version }).Count) with a number, $(@($known | Where-Object { $versions[$_.Id].updated }).Count) with a date, $($mods.Count - $known.Count) unknown"
$mods | Where-Object { !$links.ContainsKey($_.Id) } | ForEach-Object { Write-Warning "$($_.Name) ($($_.Id)) has no link to Steam." }
