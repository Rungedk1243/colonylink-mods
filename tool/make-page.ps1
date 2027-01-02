<#
.SYNOPSIS
    Makes index.html from ColonyLink's lists of tested mods (TestedMods.xml).

.DESCRIPTION
    The results are worked out from the list in the same way as in the game: nobody writes them by hand. They are kept in
    results/, one file for each version of RimWorld and ColonyLink. The page shows the newest, and people can choose an older one.
    Without -List the page is made again from what is kept.
    The links to Steam are in steam-links.json. With -Workshop, Steam is asked for the titles of new mods. Compare those that
    differ. The list has their numbers; for a mod without one, the folder of installed Workshop mods is searched for its package id.
    A mod without a link gets a line that says so.
    The list also says which version of a mod was tested, or the date of its update on Steam, and what else the mod needs.
    Lists before ColonyLink 0.6.1 do not. For those, -Workshop reads the versions from the installed mods, but only when their
    files are the tested ones. Otherwise the version is unknown.
    The bar at the top shows what checked.json says. With -Workshop, Steam is asked again: is the installed game the one that
    everybody gets now, and when was each mod updated? The date changes only when both got an answer.

.EXAMPLE
    ./tool/make-page.ps1 -List path/to/TestedMods.xml -Workshop path/to/workshop/content/294100
    ./tool/make-page.ps1 -Workshop path/to/workshop/content/294100
#>
param(
    [string]$List = '',
    [string]$Workshop = ''
)
$ErrorActionPreference = 'Stop'
$culture = [Globalization.CultureInfo]::InvariantCulture
$linkFile = Join-Path $PSScriptRoot 'steam-links.json'
$resultFolder = Join-Path $PSScriptRoot 'results'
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

$mods = @()
if ($List) {
    $root = (Read-Xml (Resolve-Path -LiteralPath $List).Path).DocumentElement
    if ($root.Name -ne 'testedMods' -or !$root.GetAttribute('game')) { throw 'This is not a list of tested mods.' }
    $mods = foreach ($e in $root.SelectNodes('mod')) {
        $unknown = @($e.SelectNodes('*') | Where-Object { $_.LocalName -notin 'run', 'action', 'limit', 'broken', 'needs' }) +
            @($e.Attributes | Where-Object { $_.Name -notin 'id', 'name', 'files', 'workshop', 'version', 'updated', 'compat' })
        if ($unknown) { throw "$($e.GetAttribute('id')): $($unknown[0].LocalName) is unknown. The list is newer than this script." }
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
            Runs = $runs; Workshop = $e.GetAttribute('workshop'); Version = $e.GetAttribute('version'); Updated = $e.GetAttribute('updated')
            Compat = $e.GetAttribute('compat') -eq 'yes'
            Needs = @($e.SelectNodes('needs') | ForEach-Object {
                $need = [ordered]@{ id = $_.GetAttribute('id'); name = $_.GetAttribute('name') }
                if ($_.GetAttribute('workshop')) { $need.workshop = $_.GetAttribute('workshop') }
                $need
            })
            # The same rule as in the game (TestedMod.Grade).
            Grade = if (!$runs) { 'nottested' } elseif ($broken) { 'broken' } elseif ($limit) { 'limits' }
                elseif ($actions -and !$open -and 'scene' -in $kinds -and 'hour' -in $kinds) { 'works' } else { 'partly' }
        }
    }
    $mods = @($mods | Sort-Object Name)
    if (!$mods) { throw 'The list is empty.' }
    $build = $mods.Builds | Sort-Object | Select-Object -Last 1
    $other = @($mods | Where-Object { $_.Builds -and $build -notin $_.Builds })
    if ($other) { Write-Warning "Not tested again with ColonyLink ${build}: $($other.Name -join ', '). They are left out of this version." }
    $mods = @($mods | Where-Object { !$_.Builds -or $build -in $_.Builds })
}

$links = Read-Table $linkFile
$missing = @($mods | Where-Object { !$links.ContainsKey($_.Id) })
$wrong = @($mods | Where-Object { $_.Workshop -and $links.ContainsKey($_.Id) -and $links[$_.Id].id -ne $_.Workshop })
if ($wrong) { throw "$($wrong.Name -join ', '): the list has another Steam number than steam-links.json." }
if ($Workshop -and $missing) {
    $found = @{}
    foreach ($m in $missing | Where-Object Workshop) { $found[$m.Workshop] = $m.Id }
    $folders = @{}
    if ($missing | Where-Object { !$_.Workshop }) { foreach ($about in Get-ChildItem -Path (Join-Path $Workshop '*/About/About.xml')) {
        # A few mods have files that cannot be read. If one of ours is among them, it ends without a link, and the end says so.
        try { $id = (Read-Xml $about.FullName).DocumentElement.SelectSingleNode('*[translate(name(), "PCKAGEID", "pckageid") = "packageid"]').InnerText.Trim().ToLowerInvariant() } catch { continue }
        if ($id -in $mods.Id -and $about.Directory.Parent.Name -match '^\d+$') { $folders[$about.Directory.Parent.Name] = $id }
    } }
    foreach ($number in $folders.Keys) { if ($folders[$number] -in $missing.Id -and $folders[$number] -notin $found.Values) { $found[$number] = $folders[$number] } }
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
}

# What is kept from before. A version belongs to the files that were tested.
$kept = @(if (Test-Path -LiteralPath $resultFolder) { Get-ChildItem -LiteralPath $resultFolder -Filter *.json | ForEach-Object { Get-Content -Raw -LiteralPath $_.FullName | ConvertFrom-Json -AsHashtable } })
if ($List) {
    # Steam's own file on this computer says when the installed update came out.
    $steam = ''
    if ($Workshop) {
        $steamFile = Join-Path (Split-Path -Parent (Split-Path -Parent ($Workshop.TrimEnd('/', '\')))) 'appworkshop_294100.acf'
        if (Test-Path -LiteralPath $steamFile) { $steam = Get-Content -Raw -LiteralPath $steamFile }
    }
    $results = foreach ($m in $mods) {
        $r = [ordered]@{ id = $m.Id; name = $m.Name; grade = $m.Grade; tested = "$(if ($m.Day) { $m.Day.ToString('yyyy-MM-dd') })"; files = $m.Files }
        if ($m.Avoid) { $r.avoid = $m.Avoid }
        $r.tried = $m.Tried
        $r.open = $m.Open
        # The full number of RimWorld in the tests with this ColonyLink.
        $full = @($m.Runs | Where-Object { $_.GetAttribute('build') -eq "$build" -and $_.GetAttribute('game') } | ForEach-Object { $_.GetAttribute('game') } | Select-Object -Unique)
        if ($full.Count -eq 1) { $r.rimworld = $full[0] }
        if ($m.Needs) { $r.needs = $m.Needs }
        if ($m.Compat) { $r.compat = $true }
        $same = $kept.mods | Where-Object { $_ -and $m.Files -and $_.id -eq $m.Id -and $_.files -eq $m.Files -and $_.updated -and $_.updated -le $r.tested } | Select-Object -First 1
        if ($m.Updated) {
            if ($m.Version) { $r.version = $m.Version }
            $r.updated = $m.Updated
        } elseif ($same) {
            if ($same.version) { $r.version = $same.version }
            $r.updated = $same.updated
        } elseif ($Workshop -and $m.Files -and $links.ContainsKey($m.Id)) {
            $number = $links[$m.Id].id
            $folder = Join-Path $Workshop $number
            $updated = if ($steam -match "`"$number`"\s*\{[^{}]*?`"timeupdated`"\s*`"(\d+)`"") { [DateTimeOffset]::FromUnixTimeSeconds([long]$Matches[1]).UtcDateTime.Date }
            $when = if ($updated) { " Steam has an update from $($updated.ToString('d MMM yyyy', $culture))." }
            if (!(Test-Path -LiteralPath $folder)) { Write-Warning "$($m.Name) is not installed, so its version is unknown." }
            elseif ((Get-FilesValue $folder) -ne $m.Files) { Write-Warning "$($m.Name) has other files than the tested ones, so the tested version is unknown.$when" }
            # The same files, but Steam sent something after the test: the number and the date may be newer than the test.
            elseif (!$updated -or $updated -gt $m.Day) { Write-Warning "$($m.Name) has the tested files, but it is not certain which version was tested.$when" }
            else {
                $own = (Read-Xml (Join-Path $folder 'About/About.xml')).DocumentElement.SelectSingleNode('modVersion')
                if ($own -and $own.InnerText.Trim()) { $r.version = $own.InnerText.Trim() }
                $r.updated = $updated.ToString('yyyy-MM-dd')
            }
        }
        $r
    }
    $result = [ordered]@{ game = $root.GetAttribute('game'); colonylink = "$build"; mods = @($results) }
    if ("$($result.game) $build" -notmatch '^\d+(\.\d+)+ \d+(\.\d+)+$') { throw 'The versions of the list cannot be read.' }
    $null = New-Item -ItemType Directory -Force $resultFolder
    [IO.File]::WriteAllText((Join-Path $resultFolder "$($result.game)-$build.json"), (($result | ConvertTo-Json -Depth 5) -replace "`r`n", "`n") + "`n", $utf8)
    $kept = @($kept | Where-Object { $_.game -ne $result.game -or $_.colonylink -ne "$build" }) + $result
}
if (!$kept) { throw 'There are no results yet. Run the script with -List.' }
# The newest first.
$kept = @($kept | Sort-Object { [version]$_.game }, { [version]$_.colonylink } -Descending)
$newest = $kept[0]

$checked = Read-Table $checkFile
if ($Workshop) {
    try {
        $apps = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent ($Workshop.TrimEnd('/', '\'))))
        $game = if ((Get-Content -Raw -LiteralPath (Join-Path $apps 'common/RimWorld/Version.txt')) -match '^\s*(\d+\.\d+\.\d+)') { $Matches[1] } else { throw 'The version of the installed game cannot be read.' }
        $installed = if ((Get-Content -Raw -LiteralPath (Join-Path $apps 'appmanifest_294100.acf')) -match '"buildid"\s*"(\d+)"') { $Matches[1] }
        # Steam itself does not tell this without a login. This public service passes on what Steam says.
        $current = (Invoke-RestMethod 'https://api.steamcmd.net/v1/info/294100' -TimeoutSec 60).data.'294100'.depots.branches.public.buildid
        if (!$installed -or $installed -ne $current) { throw 'The installed game is not the one that everybody gets now. Update it first.' }

        $linked = @($kept.mods.id | Sort-Object -Unique | Where-Object { $links.ContainsKey($_) })
        $ask = @{ itemcount = $linked.Count }
        for ($n = 0; $n -lt $linked.Count; $n++) { $ask["publishedfileids[$n]"] = $links[$linked[$n]].id }
        $answer = Invoke-RestMethod 'https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/' -Method Post -Body $ask -TimeoutSec 60
        $dates = [ordered]@{}
        foreach ($id in $linked) {
            $item = $answer.response.publishedfiledetails | Where-Object publishedfileid -eq $links[$id].id
            if (!$item -or $item.result -ne 1 -or !$item.time_updated) { throw "Steam says nothing about $id." }
            $dates[$id] = [DateTimeOffset]::FromUnixTimeSeconds($item.time_updated).UtcDateTime.ToString('yyyy-MM-dd')
        }
        $checked = [ordered]@{ game = $game; date = (Get-Date).ToString('yyyy-MM-dd'); updated = $dates }
        [IO.File]::WriteAllText($checkFile, (($checked | ConvertTo-Json) -replace "`r`n", "`n") + "`n", $utf8)
    } catch { Write-Warning "Not checked for updates, so the page keeps the old date. $($_.Exception.Message)" }
}
if (!$checked.game -or !$checked.date) { throw 'Nobody has checked for updates yet. Run the script with -Workshop.' }
function Read-Day([string]$text) { [datetime]::ParseExact($text, 'yyyy-MM-dd', $culture) }
function Format-Need($need) {
    # The name as on this page, when the mod is on it.
    $known = $newest.mods | Where-Object { $_.id -eq $need.id } | Select-Object -First 1
    $name = Format-Text $(if ($known) { $known.name } else { $need.name })
    if ($need.workshop -notmatch '^\d+$') { return $name }
    '<a href="https://steamcommunity.com/sharedfiles/filedetails/?id={0}" target="_blank" rel="noopener noreferrer">{1}</a>' -f $need.workshop, $name
}
# Is there a newer update than the one we tested? The day of the test counts only when nobody knows which one that was.
function Test-Behind($m) { $m.tested -and $checked.updated[$m.id] -and $checked.updated[$m.id] -gt $(if ($m.updated) { $m.updated } else { $m.tested }) }

$rows = foreach ($version in $kept) { foreach ($m in $version.mods | Sort-Object { $_.name }) {
    $link = $links[$m.id]
    if ($link -and $link.id -notmatch '^\d+$') { throw "$($m.id): the Steam number is not a number." }
    $name = Format-Text $m.name
    '    <li class="mod" data-grade="{0}" data-game="{1}" data-colonylink="{2}"{3}>' -f $m.grade, $version.game, $version.colonylink, $(if ($version -ne $newest) { ' hidden' })
    '      <details>'
    '      <summary><h3>{0}</h3> <span class="grade {1}">{2}</span></summary>' -f $name, $m.grade, $grades[$m.grade]
    '      <div class="more">'
    '      <div>'
    if ($link) { '        <p><a href="https://steamcommunity.com/sharedfiles/filedetails/?id={0}" target="_blank" rel="noopener noreferrer" aria-label="See {1} on Steam">See it on Steam</a></p>' -f $link.id, $name }
    if (!$link) { '        <p class="small">We have no Steam page for this mod.</p>' } elseif ($link.title -cne $m.name) { '        <p class="small">On Steam: {0}</p>' -f (Format-Text $link.title) }
    if ($m.tested) {
        $own = if ($m.version) { "Mod $($m.version)" } elseif ($m.updated) { 'Mod updated ' + (Read-Day $m.updated).ToString('d MMM yyyy', $culture) } else { 'Mod version unknown' }
        '        <p class="tags"><span>RimWorld {0}</span> <span>ColonyLink {1}</span> <span>{2}</span></p>' -f $(if ($m.rimworld) { $m.rimworld } else { $version.game }), $version.colonylink, (Format-Text $own)
        '        <p class="small">Tested {0}</p>' -f (Format-Day (Read-Day $m.tested))
        if (Test-Behind $m) { '        <p class="small">Updated on Steam {0}, after the version we tested</p>' -f (Format-Day (Read-Day $checked.updated[$m.id])) }
    }
    $steam = if ($link) { "https://steamcommunity.com/sharedfiles/filedetails/?id=$($link.id)" } else { '' }
    $report = "$repo/issues/new?template=problem.yml&title=$([uri]::EscapeDataString("Problem: $($m.name)"))&mod=$([uri]::EscapeDataString($m.name))&steam=$([uri]::EscapeDataString($steam))"
    '        <p class="small"><a href="{0}" target="_blank" rel="noopener noreferrer" aria-label="Report a problem with {1}">Report a problem</a></p>' -f (Format-Text $report), $name
    '      </div>'
    '      <dl>'
    if ($m.avoid) { '        <div class="avoid"><dt>{0}</dt><dd>{1}</dd></div>' -f $(if ($m.grade -eq 'broken') { 'Problem' } else { 'Watch out' }), (Format-Text $m.avoid) }
    $needs = @($m.needs | Where-Object { $_ } | ForEach-Object { Format-Need $_ }) + @(if ($m.compat) { 'ColonyLink Compat, for playing together' })
    if ($needs) { '        <div><dt>Needs</dt><dd>{0}.</dd></div>' -f ($needs -join '<br>') }
    if ($m.grade -ne 'nottested') { '        <div><dt>Tried</dt><dd>{0}</dd></div>' -f $(if ($m.tried) { Format-List $m.tried } else { 'Only that it runs in a shared game.' }) }
    if ($m.open) { '        <div><dt>Not tried</dt><dd>{0}</dd></div>' -f (Format-List $m.open) }
    '      </dl>'
    '      </div>'
    '      </details>'
    '    </li>'
} }
$behind = @($newest.mods | Where-Object { Test-Behind $_ })
# A result that only an older version has gets a button too. The page counts again when another version is chosen.
$filters = @('      <button type="button" data-grade="all" aria-pressed="true">All (<span>{0}</span>)</button>' -f $newest.mods.Count)
foreach ($g in $grades.Keys) {
    $n = @($newest.mods | Where-Object { $_.grade -eq $g }).Count
    if ($g -in $kept.mods.grade) { $filters += '      <button type="button" data-grade="{0}" aria-pressed="false">{1} (<span>{2}</span>)</button>' -f $g, $grades[$g], $n }
}
function Format-Option([string[]]$all) { foreach ($v in $all) { '          <option value="{0}">{0}{1}</option>' -f $v, $(if ($v -eq $all[0]) { ' (newest)' }) } }
$games = @($kept.game | Select-Object -Unique)
$builds = @($kept.colonylink | Sort-Object { [version]$_ } -Descending -Unique)
$page = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'template.html')).Replace("`r`n", "`n")
$values = @{
    current = Format-Text $checked.game; checked = Format-Day (Read-Day $checked.date)
    news = if ($behind.Count -eq 1) { '1 mod has been updated on Steam since our test.' } elseif ($behind.Count) { "$($behind.Count) mods have been updated on Steam since our tests." } else { 'No mod has been updated on Steam since our tests.' }
    version = $newest.colonylink; games = (Format-Option $games) -join "`n"; builds = (Format-Option $builds) -join "`n"
    date = Format-Day (Read-Day ($newest.mods.tested | Sort-Object | Select-Object -Last 1)); total = "$($newest.mods.Count)"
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

foreach ($version in $kept) {
    $all = $version.mods
    "RimWorld $($version.game), ColonyLink $($version.colonylink): $($all.Count) mods. $(($grades.Keys | Where-Object { $_ -in $all.grade } | ForEach-Object { $g = $_; "$($grades[$g]) $(@($all | Where-Object { $_.grade -eq $g }).Count)" }) -join ', ')"
    "  Mod versions: $(@($all | Where-Object { $_.version }).Count) with a number, $(@($all | Where-Object { !$_.version -and $_.updated }).Count) with a date, $(@($all | Where-Object { !$_.updated }).Count) unknown"
}
"Checked for updates $($values.checked), RimWorld $($values.current). $($values.news)"
$newest.mods | Where-Object { !$links.ContainsKey($_.id) } | ForEach-Object { Write-Warning "$($_.name) ($($_.id)) has no link to Steam." }
