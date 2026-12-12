# Checks the Assigned Suits XML files: each parses, filelist.xml lists the text file, ModConfig.xml lists only
# files that exist (init.lua as the one autorun, the settings client only), and every Mod Settings entry has its
# three texts under the package's prefix. Ported from Hold Fire's tests/check_xml.ps1. Reads the installed game and
# LuaCs read-only.
#   pwsh -NoProfile -File tests/check_xml.ps1 [-GameDir "<Steam>/steamapps/common/Barotrauma"]
# Without -GameDir (or $env:BAROTRAUMA_DIR) the check of the installed LuaCs's own ModConfig and settings shapes
# is skipped.
param(
    [string]$GameDir = $env:BAROTRAUMA_DIR
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$mod = Join-Path $repo 'AssignedSuits'
$failures = 0

function Test-Check([string]$Name, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) {
        Write-Output "ok   $Name"
    } else {
        Write-Output "FAIL $Name $Detail"
        $script:failures++
    }
}

function Read-Xml([string]$Path) {
    [xml](Get-Content -Raw -LiteralPath $Path)
}

$files = @('filelist.xml', 'Texts/English.xml', 'ModConfig.xml', 'Config/Settings.xml')
$docs = @{}
foreach ($file in $files) {
    $path = Join-Path $mod $file
    try {
        $docs[$file] = Read-Xml $path
        Test-Check "parses: $file" $true
    } catch {
        Test-Check "parses: $file" $false $_.Exception.Message
    }
}
if ($docs.Count -ne $files.Count) {
    Write-Output "$failures failed"
    exit 1
}

$package = $docs['filelist.xml'].contentpackage
Test-Check 'filelist: name' ($package.name -eq 'Assigned Suits') "got '$($package.name)'"
# The mod version and init.lua's VERSION must agree.
$luaVersion = [regex]::Match([IO.File]::ReadAllText((Join-Path $mod 'Lua/Autorun/init.lua')),
    'AssignedSuits\.VERSION = "([^"]+)"').Groups[1].Value
Test-Check 'filelist: modversion matches init.lua VERSION' ($luaVersion -ne '' -and $package.modversion -eq $luaVersion) "filelist '$($package.modversion)' vs VERSION '$luaVersion'"
Test-Check 'filelist: corepackage false' ($package.corepackage -eq 'false')
$textEntries = @($package.SelectNodes('Text') | ForEach-Object { $_.file })
Test-Check 'filelist: lists Texts/English.xml as a Text file' (($textEntries.Count -eq 1) -and
    ($textEntries[0] -eq '%ModDir%/Texts/English.xml')) "got '$($textEntries -join ', ')'"
foreach ($entry in $package.ChildNodes) {
    if ($entry.NodeType -ne 'Element') { continue }
    $relative = $entry.file -replace '^%ModDir%/', ''
    Test-Check "filelist: $relative exists" (($relative -ne '') -and (Test-Path -LiteralPath (Join-Path $mod $relative)))
}
Test-Check 'filelist: does not list ModConfig.xml (LuaCs reads it by path)' (
    -not ((Get-Content -Raw -LiteralPath (Join-Path $mod 'filelist.xml')) -match 'ModConfig'))

# ModConfig.xml (LuaCs): with it LuaCs stops scanning Lua/Autorun, so init.lua is listed; init.lua loads the other
# modules itself with dofile, so they are not listed (see the comment in ModConfig.xml).
$modConfig = $docs['ModConfig.xml'].DocumentElement
Test-Check 'modconfig: root is ModConfig' ($modConfig.LocalName -eq 'ModConfig')
foreach ($node in $modConfig.SelectNodes('*')) {
    $relative = $node.File -replace '^%ModDir%/', ''
    Test-Check "modconfig: $($node.LocalName) $relative exists" (($relative -ne '') -and
        (Test-Path -LiteralPath (Join-Path $mod $relative)))
}
$luaEntries = @($modConfig.SelectNodes('Lua'))
$gotLua = ($luaEntries | ForEach-Object { "$($_.File),$($_.IsAutorun),$($_.Target),$($_.LoadPriority)" }) -join ' '
Test-Check 'modconfig: one Lua entry, init.lua, autorun on every side' (
    $gotLua -eq '%ModDir%/Lua/Autorun/init.lua,true,,') "got '$gotLua'"
$configs = @($modConfig.SelectNodes('Config'))
Test-Check 'modconfig: one Config, client only' (($configs.Count -eq 1) -and
    ($configs[0].File -eq '%ModDir%/Config/Settings.xml') -and ($configs[0].Target -eq 'Client'))
Test-Check 'modconfig: only Lua and Config entries' ($modConfig.SelectNodes('*').Count -eq ($luaEntries.Count + $configs.Count))
# Every dofile in init.lua names a file that exists, since none of them is listed.
$dofiles = [regex]::Matches([IO.File]::ReadAllText((Join-Path $mod 'Lua/Autorun/init.lua')),
    'dofile\(AS\.Path \.\. "([^"]+)"\)') | ForEach-Object { $_.Groups[1].Value }
Test-Check 'init.lua: loads modules with dofile' (@($dofiles).Count -gt 0)
foreach ($file in $dofiles) {
    Test-Check "init.lua: dofile $file exists" (Test-Path -LiteralPath (Join-Path $mod ($file -replace '^/', '')))
}

# Mod Settings file (LuaCs Configuration/Settings/Setting); texts keyed by the encoded package name.
$texts = $docs['Texts/English.xml'].DocumentElement
Test-Check 'texts: infotexts root, English' (($texts.LocalName -eq 'infotexts') -and ($texts.language -eq 'English'))
$packageIdent = [Xml.XmlConvert]::EncodeLocalName($package.name)
Test-Check 'settings: package text prefix' ($packageIdent -eq 'Assigned_x0020_Suits') "got '$packageIdent'"
$expectedSettings = [ordered]@{
    'PickerKey'          = 'control=F7'
    'SuitUpKey'          = 'control=F8'
    'DismissIndoorSuits' = 'bool=true'
}
$settingNodes = $docs['Config/Settings.xml'].SelectNodes('/Configuration/Settings/Setting')
$gotSettings = ($settingNodes | ForEach-Object { "$($_.Name):$($_.Type)=$($_.Value)" }) -join ' '
$wantSettings = ($expectedSettings.GetEnumerator() | ForEach-Object { "$($_.Key):$($_.Value)" }) -join ' '
Test-Check 'settings: names, types and defaults' ($gotSettings -eq $wantSettings) "`n  got:  $gotSettings`n  want: $wantSettings"
foreach ($setting in $settingNodes) {
    $name = $setting.Name
    $isValidName = $true
    try { [void][Xml.XmlConvert]::VerifyName($name) } catch { $isValidName = $false }
    Test-Check "settings: $name is a valid XML name" ($isValidName -and ($name -notmatch '\s'))
    foreach ($field in @('DisplayName', 'Tooltip', 'DisplayCategory')) {
        $node = $texts.SelectSingleNode("$packageIdent.$name.$field")
        Test-Check "settings: $name has $field text" (($null -ne $node) -and ($node.InnerText.Trim() -ne ''))
    }
}
# The page puts a heading each time the category changes (LuaCsPackageSettings.cs:88-97): the keys share one, the
# indoor-suits checkbox has its own.
function Get-Category([string]$Name) { $texts.SelectSingleNode("$packageIdent.$Name.DisplayCategory").InnerText }
Test-Check 'settings: the two keys share a category' ((Get-Category 'PickerKey') -eq (Get-Category 'SuitUpKey'))
Test-Check 'settings: the checkbox has its own category' ((Get-Category 'DismissIndoorSuits') -ne (Get-Category 'PickerKey'))
Test-Check 'settings: the suit-up tooltip names the multiplayer rule' (
    $texts.SelectSingleNode("$packageIdent.SuitUpKey.Tooltip").InnerText -match 'only the captain or an admin')
# Every settings text uses the current package's prefix: none is left under an old package name.
$staleKeys = @($texts.ChildNodes | Where-Object { $_.NodeType -eq 'Element' -and
    -not $_.LocalName.StartsWith("$packageIdent.", [StringComparison]::Ordinal) } | ForEach-Object { $_.LocalName })
Test-Check 'settings: no text key under another prefix' ($staleKeys.Count -eq 0) "got '$($staleKeys -join ', ')'"
# The Lua reads the settings by these names, and finds the package by this name.
$ui = [IO.File]::ReadAllText((Join-Path $mod 'Lua/ui.lua'))
foreach ($name in $expectedSettings.Keys) {
    Test-Check "ui.lua: reads setting $name" ($ui -match "package, `"$name`"\)")
}
Test-Check 'ui.lua: package name matches filelist' ($ui -match ('UI\.PACKAGE_NAME = "' + [regex]::Escape($package.name) + '"'))

if ([string]::IsNullOrWhiteSpace($GameDir)) {
    Write-Output 'skip installed LuaCs shape check: pass -GameDir or set BAROTRAUMA_DIR'
} else {
    # The installed LuaCs package uses the same ModConfig and Config shapes.
    $luaCsDir = Join-Path $GameDir '../../workshop/content/602960/2559634234'
    if (Test-Path -LiteralPath (Join-Path $luaCsDir 'ModConfig.xml')) {
        $luaCsConfig = (Read-Xml (Join-Path $luaCsDir 'ModConfig.xml')).DocumentElement
        Test-Check 'LuaCs: ModConfig root and Lua/Config elements' (($luaCsConfig.LocalName -eq 'ModConfig') -and
            ($luaCsConfig.SelectNodes('Lua').Count -gt 0) -and ($luaCsConfig.SelectNodes('Config').Count -gt 0))
        Test-Check 'LuaCs: Lua entries use File and IsAutorun' (
            $null -ne $luaCsConfig.SelectSingleNode("Lua[@File and @IsAutorun='true']"))
        $luaCsSettingsPath = Join-Path $luaCsDir 'Config/SettingsShared.xml'
        if (Test-Path -LiteralPath $luaCsSettingsPath) {
            $luaCsSettings = Read-Xml $luaCsSettingsPath
            Test-Check 'LuaCs: Configuration/Settings/Setting shape' (
                $luaCsSettings.SelectNodes('/Configuration/Settings/Setting').Count -gt 0)
        } else {
            Write-Output "skip LuaCs settings shape check: $luaCsSettingsPath not found"
        }
        $luaCsName = (Read-Xml (Join-Path $luaCsDir 'filelist.xml')).contentpackage.name
        Write-Output "info installed LuaCs package name: $luaCsName"
    } else {
        Write-Output "skip LuaCs shape check: $luaCsDir not found"
    }
}

Write-Output "$failures failed"
exit $(if ($failures -eq 0) { 0 } else { 1 })
