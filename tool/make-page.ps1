<#
.SYNOPSIS
    Makes index.html from ColonyLink's list of tested mods (TestedMods.xml).

.DESCRIPTION
    The results are worked out from the list in the same way as in the game: nobody writes them by hand.
    The links to Steam are in steam-links.json. With -Workshop, mods without a link are looked up in that folder of
    installed Workshop mods by their package id, and Steam is asked for their titles. Compare those that differ.
    A mod without a link gets a line that says so.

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
        Id = $e.GetAttribute('id'); Name = $e.GetAttribute('name'); Tried = $tried; Open = $open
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

$links = @{}
if (Test-Path -LiteralPath $linkFile) { $links = Get-Content -Raw -LiteralPath $linkFile | ConvertFrom-Json -AsHashtable }
$missing = @($mods | Where-Object { !$links.ContainsKey($_.Id) })
if ($Workshop -and $missing) {
    $found = @{}
    foreach ($about in Get-ChildItem -Path (Join-Path $Workshop '*/About/About.xml')) {
        # A few mods have files that cannot be read. If one of ours is among them, it ends without a link, and the end says so.
        try { $id = (Read-Xml $about.FullName).DocumentElement.SelectSingleNode('*[translate(name(), "PCKAGEID", "pckageid") = "packageid"]').InnerText.Trim().ToLowerInvariant() } catch { continue }
        if ($id -in $missing.Id -and $about.Directory.Parent.Name -match '^\d+$') { $found[$about.Directory.Parent.Name] = $id }
    }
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
    $sorted = [ordered]@{}
    foreach ($id in $links.Keys | Sort-Object) { $sorted[$id] = [ordered]@{ id = $links[$id].id; title = $links[$id].title } }
    [IO.File]::WriteAllText($linkFile, (($sorted | ConvertTo-Json) -replace "`r`n", "`n") + "`n", $utf8)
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
    if ($m.Day) { '        <p class="small">Tested {0}</p>' -f (Format-Day $m.Day) }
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
    version = "$($mods.Builds | Sort-Object | Select-Object -Last 1)"; game = Format-Text $root.GetAttribute('game')
    date = Format-Day ($mods.Day | Sort-Object | Select-Object -Last 1); total = "$($mods.Count)"
    repo = $repo; filters = $filters -join "`n"; mods = $rows -join "`n"
}
foreach ($key in $values.Keys) { $page = $page.Replace("{{$key}}", $values[$key]) }
if ($page -match '\{\{\w+\}\}') { throw "Nothing was filled in for $($Matches[0])." }
[IO.File]::WriteAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'index.html'), $page, $utf8)

"index.html: $($mods.Count) mods for ColonyLink $($values.version), $(@($mods | Where-Object { $links.ContainsKey($_.Id) }).Count) with a link to Steam."
$mods | Group-Object Grade | ForEach-Object { "  $($grades[$_.Name]): $($_.Count)" }
$mods | Where-Object { !$links.ContainsKey($_.Id) } | ForEach-Object { Write-Warning "$($_.Name) ($($_.Id)) has no link to Steam." }
