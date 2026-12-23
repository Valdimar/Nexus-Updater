<#
 Nexus-Updater.ps1 - installs and updates Windower addons from GitHub repos (or from a folder of zips).
 Runs OUTSIDE the game: double-click Nexus-Updater.exe, the window that runs this script (or run this script in
 PowerShell for the text menu). The game never makes a network request.

 First run: it lists the addons with a line on what each does, you pick the ones you want, and it installs
 just those. The list is saved next to the script (my-addons.json). Every later run asks:
     1) Update my addons    2) Add more addons    3) Stop managing an addon    Q) Quit

 Nothing is changed until you've seen the plan and typed y. Before changing an addon it zips the installed
 folder into <Windower4>\addon-backups. It never touches data\ (settings, history) and never replaces an
 existing libs\*.dll (a loaded DLL is locked, and you build your own).

 Options (all optional):
   -ZipFolder <dir>     use zips like GearGrid-v0.10.zip in that folder instead of GitHub
   -Windower <dir>      your Windower4 folder (otherwise addons.json, the usual places, or it asks)
   -List                just list the addons and what's installed, then stop
   -Update              update the addons on your list, no menu
   -Add <names>         add these addons to your list and install them, no menu (-Add Nexus,GearGrid)
   -DryRun              show the plan, change nothing
   -Yes                 don't ask "install these now?" (for scripts)
   -Config <file>       a different addons.json
   -SelfUpdate          update Nexus-Updater itself from its GitHub repo, then stop
   -NoSelfCheck         don't check GitHub for a newer Nexus-Updater at start
   -FullCheck           download every addon to compare versions (skips the quick check below)
   -Status              (for Nexus-Updater.exe) print one line "NXU-STATUS <json>": every addon, yours or not,
                        installed and latest version; never asks anything, changes nothing but the check memory
   -Backups <folder>    where old versions are backed up before an update (saved in my-addons.json);
                        also -Backups off (no backups), on, or default (Windower4\addon-backups)
   -Set A,B,...         (for Nexus-Updater.exe) your list becomes exactly these (plus Nexus), and each one is
                        installed or updated; addons left out only leave the list, their files stay

 Quick check (0.6): before downloading an addon it reads only its main .lua from raw.githubusercontent.com,
 all addons at once, and remembers each file's ETag in my-addons.json. Next time GitHub answers "not
 modified" for an unchanged file, so nothing is read. Only addons with a newer version are downloaded.

 The updater keeps itself current too: at start it reads $UpdaterVersion from the copy on GitHub
 (Valdimar/Nexus-Updater, set under "updater" in addons.json) and says when there's a newer one; menu
 choice U (or -SelfUpdate) downloads it, backs up the old files into updater-backups\ and restarts.
#>
param(
    [string]$ZipFolder = '',
    [string]$Windower = '',
    [string]$Config = '',
    [switch]$List,
    [switch]$Update,
    [string[]]$Add = @(),
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$SelfUpdate,
    [switch]$NoSelfCheck,
    [switch]$FullCheck,
    [switch]$Status,
    [string[]]$Set = @(),
    [string]$Backups = ''
)

# This updater's own version. The self-update compares it with the same line in the copy on GitHub,
# piece by piece like addon versions (0.10 > 0.9). Bump it with every release of the updater.
$UpdaterVersion = '0.8.8'

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
Add-Type -AssemblyName System.IO.Compression.FileSystem
# run by Nexus-Updater.exe (output read by the window): send text as UTF-8
try { if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } } catch {}
# -File passes "-Add A,B" as one string "A,B": split names on commas ourselves
$Add = @($Add | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$SetGiven = $PSBoundParameters.ContainsKey('Set')
$BackupsGiven = $PSBoundParameters.ContainsKey('Backups')
$Set = @($Set | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Remove-Item -Force -Path (Join-Path $here 'Nexus-Updater.exe.old') -ErrorAction SilentlyContinue
$startParams = @{}; foreach ($k in $PSBoundParameters.Keys) { $startParams[$k] = $PSBoundParameters[$k] }
$remoteUpdater = $null
if (-not $Config) { $Config = Join-Path $here 'addons.json' }
if (-not (Test-Path $Config)) { throw "Can't find $Config" }
$cfg = Get-Content -Raw -Path $Config | ConvertFrom-Json
$statePath = Join-Path $here 'my-addons.json'

# ---- where Windower is --------------------------------------------------------------------------
# You choose the Windower4 folder once (a folder picker, like Trust's installer); it's remembered in
# my-addons.json. Addons always go INSIDE it: <Windower4>\addons\<addon folder>.
$state = $null
if (Test-Path $statePath) { try { $state = Get-Content -Raw -Path $statePath | ConvertFrom-Json } catch { $state = $null } }
# what the quick check saw last time, per addon: url, etag, version (saved in my-addons.json as "remote")
$remoteCache = @{}
# where old versions are zipped before an update: your own folder (backupDir) or Windower4\addon-backups,
# or not at all (backupsOff); a chosen folder is kept while backups are off, so turning them on brings it back
$customBackup = $null; $backupsOff = $false
if ($state) {
    if ($state.backupDir) { $customBackup = [string]$state.backupDir }
    if ($state.backupsOff -eq $true) { $backupsOff = $true }
}
if ($state -and $state.remote) { foreach ($pr in $state.remote.PSObject.Properties) { $remoteCache[$pr.Name] = $pr.Value } }

function Resolve-Windower {
    # accepts the Windower4 folder, or its addons folder; returns the Windower4 folder or $null
    param([string]$p)
    if (-not $p) { return $null }
    $p = $p.Trim().Trim('"').TrimEnd('\')
    if (-not $p -or -not (Test-Path $p)) { return $null }
    if ((Split-Path -Leaf $p) -ieq 'addons') { $p = Split-Path -Parent $p }
    if (Test-Path (Join-Path $p 'addons')) { return (Resolve-Path $p).Path }
    return $null
}

function Pick-Folder {
    param([string]$start, [string]$desc = 'Select your Windower4 folder (the one that contains "addons")', [bool]$newFolder = $false)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $d = New-Object System.Windows.Forms.FolderBrowserDialog
        $d.Description = $desc
        $d.ShowNewFolderButton = $newFolder
        if ($start -and (Test-Path $start)) { $d.SelectedPath = $start }
        if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return $d.SelectedPath }
        return $null
    } catch {
        return (Read-Host ('Type the path: ' + $desc))
    }
}

function Choose-Windower {
    # guesses are only where the picker starts; nothing is used until you've picked it
    $guesses = @((Join-Path $env:ProgramFiles 'Windower4'), (Join-Path ${env:ProgramFiles(x86)} 'Windower4'),
        (Join-Path $env:USERPROFILE 'Documents\Windower4'), (Join-Path $env:USERPROFILE 'Windower4'),
        'C:\Windower4', 'D:\Windower4', (Split-Path -Parent $here))
    $start = $null
    foreach ($g in $guesses) { if ($g -and (Resolve-Windower $g)) { $start = Resolve-Windower $g; break } }
    for ($try = 0; $try -lt 4; $try++) {
        Write-Host 'Choose your Windower4 folder (a window will open)...' -ForegroundColor Cyan
        $pick = Pick-Folder $start
        if (-not $pick) { throw 'No folder chosen. Run again and pick your Windower4 folder.' }
        $r = Resolve-Windower $pick
        if ($r) { return $r }
        Write-Host "That folder has no 'addons' folder inside it. Pick the Windower4 folder itself." -ForegroundColor Yellow
    }
    throw 'Windower4 folder not found.'
}

function Set-Windower {
    param([string]$path)
    $script:win = $path
    $script:addonsDir = Join-Path $path 'addons'
    $script:backupDir = if ($script:customBackup) { $script:customBackup } else { Join-Path $path 'addon-backups' }
}

$win = Resolve-Windower $Windower
if (-not $win -and $state -and $state.windower) { $win = Resolve-Windower ([string]$state.windower) }
if (-not $win -and $cfg.windower) { $win = Resolve-Windower ([string]$cfg.windower) }
# -Status never opens the folder picker: the window asks for the folder itself
if (-not $win -and -not $Status) { $win = Choose-Windower }
if ($win) { Set-Windower $win } else { $addonsDir = $null; $backupDir = $null }

# ---- the list of addons you manage (saved locally) ----------------------------------------------
function Load-Mine {
    if (-not (Test-Path $statePath)) { return }
    try {
        $s = Get-Content -Raw -Path $statePath | ConvertFrom-Json
        foreach ($n in @($s.installed)) { if ($n) { $n } }
    } catch { }
}
function Save-Mine {
    param([string[]]$names)
    $o = [pscustomobject]@{ windower = $script:win; installed = @($names | Sort-Object -Unique); remote = $script:remoteCache
        backupDir = $script:customBackup; backupsOff = [bool]$script:backupsOff }
    $o | ConvertTo-Json -Depth 5 | Set-Content -Path $statePath -Encoding UTF8
}
function Save-Cache {
    # writes the quick-check memory, keeping the list as it is on disk (not on a dry run)
    # never creates the file: a missing my-addons.json is what makes a run the first one
    if ($DryRun -or -not (Test-Path $statePath)) { return }
    Save-Mine @(Load-Mine)
}

# ---- helpers ------------------------------------------------------------------------------------
function Get-AddonVersion {
    # _addon.version = '1.18' in the addon's main .lua: <Folder>.lua if there is one, else the first
    # top-level .lua that has the line
    param([string]$dir, [string]$folder)
    if (-not (Test-Path $dir)) { return $null }
    $files = @(Get-ChildItem -Path $dir -Filter '*.lua' -File -ErrorAction SilentlyContinue)
    $first = @($files | Where-Object { $_.BaseName -ieq $folder })
    $rest  = @($files | Where-Object { $_.BaseName -ine $folder })
    foreach ($f in ($first + $rest)) {
        $txt = Get-Content -Raw -Path $f.FullName -ErrorAction SilentlyContinue
        if ($txt -match '_addon\.version\s*=\s*[''"]([^''"]+)[''"]') { return $Matches[1] }
    }
    return $null
}

function Compare-Version {
    # -1 / 0 / 1 piece by piece, so 0.10 > 0.9 and 1.18 > 1.9
    param([string]$a, [string]$b)
    $pa = @($a -split '[.\-_]'); $pb = @($b -split '[.\-_]')
    $n = [Math]::Max($pa.Count, $pb.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; $y = 0
        if ($i -lt $pa.Count) { [void][int]::TryParse(($pa[$i] -replace '\D', ''), [ref]$x) }
        if ($i -lt $pb.Count) { [void][int]::TryParse(($pb[$i] -replace '\D', ''), [ref]$y) }
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    return 0
}

function Find-Zip {
    param($a)
    if (-not $ZipFolder -or -not (Test-Path $ZipFolder)) { return $null }
    $cand = @(Get-ChildItem -Path $ZipFolder -Filter '*.zip' -File |
        Where-Object { $_.Name -imatch ('^' + [regex]::Escape($a.name) + '[-_ ]?v?\d') } |
        Sort-Object LastWriteTime -Descending)
    if ($cand.Count -eq 0) { return $null }
    return $cand[0]
}

function Test-Available {
    # can this addon be installed from the current source?
    param($a)
    if ($ZipFolder) { return ($null -ne (Find-Zip $a)) }
    return ($a.enabled -ne $false)
}

function Get-Source {
    # Returns the folder holding the new copy of the addon, extracted under $tmp (or $null)
    param($a, [string]$tmp)
    $dest = Join-Path $tmp $a.folder
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $zip = Join-Path $tmp ($a.folder + '.zip')
    if ($ZipFolder) {
        $z = Find-Zip $a
        if (-not $z) { return $null }
        Copy-Item -Path $z.FullName -Destination $zip
    } else {
        $branch = if ($cfg.branch) { $cfg.branch } else { 'main' }
        $headers = @{ 'User-Agent' = 'Nexus-Updater' }
        if ($env:GITHUB_TOKEN) {
            # private repo: the API's zip link, with your token (set GITHUB_TOKEN yourself; never saved)
            $url = "https://api.github.com/repos/$($a.repo)/zipball/$branch"
            $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)"
        } else {
            $url = "https://github.com/$($a.repo)/archive/refs/heads/$branch.zip"
        }
        Invoke-WebRequest -UseBasicParsing -Uri $url -Headers $headers -OutFile $zip
    }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
    # the addon's root inside the extracted tree: GitHub zips have one top folder, then 'path'
    $root = $dest
    $tops = @(Get-ChildItem -Path $dest -Directory)
    $loose = @(Get-ChildItem -Path $dest -File)
    if ($tops.Count -eq 1 -and $loose.Count -eq 0) { $root = $tops[0].FullName }
    if (-not $ZipFolder -and $a.path) {
        $p = Join-Path $root $a.path
        if (Test-Path $p) { $root = $p }
    } elseif ($ZipFolder) {
        # a delivered zip has the addon folder at its top: Nexus\Nexus.lua
        $p = Join-Path $root $a.folder
        if (Test-Path $p) { $root = $p }
        else {
            $p2 = Join-Path $dest $a.folder
            if (Test-Path $p2) { $root = $p2 }
        }
    }
    return $root
}

function Copy-Addon {
    # copies every file from $src to $dst except data\, existing libs\*.dll and .git stuff
    param([string]$src, [string]$dst)
    $notes = @()
    $srcFull = (Resolve-Path $src).Path.TrimEnd('\')
    foreach ($f in (Get-ChildItem -Path $srcFull -Recurse -File -Force)) {
        $rel = $f.FullName.Substring($srcFull.Length + 1)
        if ($rel -match '^(\.git|\.github)(\\|$)') { continue }
        if ($rel -match '^data(\\|$)') { continue }
        $target = Join-Path $dst $rel
        if ($rel -match '^libs\\.*\.dll$' -and (Test-Path $target)) {
            $h1 = (Get-FileHash $f.FullName).Hash; $h2 = (Get-FileHash $target).Hash
            if ($h1 -ne $h2) { $notes += "DLL differs, left alone: $rel (unload the addon and copy it yourself if you want it)" }
            continue
        }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        try { Copy-Item -Path $f.FullName -Destination $target -Force }
        catch { throw "Couldn't write $rel ($($_.Exception.Message)). Unload the addon in game (//lua u <addon>) and run again." }
    }
    return $notes
}

function Wrap-Text {
    param([string]$text, [int]$width)
    $lines = @(); $cur = ''
    foreach ($w in ($text -split '\s+')) {
        if ($cur.Length -gt 0 -and ($cur.Length + 1 + $w.Length) -gt $width) { $lines += $cur; $cur = $w }
        elseif ($cur.Length -eq 0) { $cur = $w }
        else { $cur = $cur + ' ' + $w }
    }
    if ($cur.Length -gt 0) { $lines += $cur }
    return $lines
}

function Add-Required {
    # entries plus the always-installed addons (Nexus) that aren't in them or on the list yet
    param($entries, [string[]]$mine)
    $out = @($entries)
    foreach ($a in $cfg.addons) {
        if ($a.required -eq $true -and ($mine -notcontains $a.name) -and -not (@($out | Where-Object { $_.name -eq $a.name }))) { $out += $a }
    }
    return $out
}

function Get-Entry {
    param([string]$name)
    foreach ($a in $cfg.addons) { if ($a.name -ieq $name -or $a.folder -ieq $name) { return $a } }
    return $null
}

# ---- updating the updater itself ----------------------------------------------------------------
# Where the updater's own files live: "updater" in addons.json, else Valdimar/Nexus-Updater, branch main,
# files at the repo root. Your my-addons.json and your windower/branch settings in addons.json are kept.
function Get-UpdaterSource {
    $u = $cfg.updater
    $repo   = if ($u -and $u.repo)   { [string]$u.repo }   else { 'Valdimar/Nexus-Updater' }
    $branch = if ($u -and $u.branch) { [string]$u.branch } else { 'main' }
    $path   = if ($u -and $u.path)   { [string]$u.path }   else { '' }
    return [pscustomobject]@{ Repo = $repo; Branch = $branch; Path = $path }
}

# the updater's own file goes through the same quick check as the addons (one more small request, with
# its ETag remembered under this name), so its version can be shown above the addon list
$UpdaterKey = '(Nexus-Updater)'
function Get-UpdaterSpec {
    $u = Get-UpdaterSource
    $file = if ($u.Path) { ($u.Path.Trim('/') + '/Nexus-Updater.ps1') } else { 'Nexus-Updater.ps1' }
    return [pscustomobject]@{ Name = $UpdaterKey; Repo = $u.Repo; Branch = $u.Branch; Urls = @("https://raw.githubusercontent.com/$($u.Repo)/$($u.Branch)/$file");
        Pattern = '(?m)^\s*\$UpdaterVersion\s*=\s*[''"]([^''"]+)[''"]' }
}

function Show-UpdaterLine {
    # one line with this updater's version and, when the quick check found one, GitHub's
    # (through GitHub's API this is at most about a minute behind a push; if the API didn't answer it came
    # from the raw file, up to 5 minutes behind. U itself reads the version from the downloaded zip)
    param($remote)
    if (-not $remote) { Write-Host "Nexus-Updater v$UpdaterVersion (couldn't check GitHub for a newer one)" -ForegroundColor DarkGray; return }
    $cmp = Compare-Version $remote $UpdaterVersion
    if ($cmp -gt 0) { Write-Host "Nexus-Updater v$UpdaterVersion  -  NEW VERSION v$remote available: choose U in the menu to update it" -ForegroundColor Yellow }
    elseif ($cmp -lt 0) { Write-Host "Nexus-Updater v$UpdaterVersion (newer than GitHub's v$remote)" -ForegroundColor DarkGray }
    else { Write-Host "Nexus-Updater v$UpdaterVersion (latest)" -ForegroundColor DarkGray }
}

function Test-UpdaterUpdate {
    # quiet check at start (the updater's file only)
    $q = Invoke-QuickChecks @(Get-UpdaterSpec)
    $script:remoteUpdater = Get-QuickVersion $UpdaterKey $q
    Save-Cache
    Show-UpdaterLine $script:remoteUpdater
}

function Merge-AddonsJson {
    # the new addons.json with your own "windower" and "branch" from the old one put back; returns the
    # merged text, or $null when there's nothing of yours to keep (then the file is copied as it is)
    param([string]$oldPath, [string]$newPath)
    if (-not (Test-Path $oldPath)) { return $null }
    try { $old = Get-Content -Raw -Path $oldPath | ConvertFrom-Json; $new = Get-Content -Raw -Path $newPath | ConvertFrom-Json } catch { return $null }
    $keepWin = ($old.windower -and [string]$old.windower -ne [string]$new.windower)
    $keepBranch = ($old.branch -and [string]$old.branch -ne 'main' -and [string]$old.branch -ne [string]$new.branch)
    if (-not $keepWin -and -not $keepBranch) { return $null }
    if ($keepWin) { $new | Add-Member -NotePropertyName windower -NotePropertyValue ([string]$old.windower) -Force }
    if ($keepBranch) { $new | Add-Member -NotePropertyName branch -NotePropertyValue ([string]$old.branch) -Force }
    return ($new | ConvertTo-Json -Depth 10)
}

function Invoke-SelfUpdate {
    # downloads the updater's repo (the zip, which isn't behind raw.githubusercontent.com's 5-minute cache),
    # reads $UpdaterVersion from the downloaded copy, asks, backs up the files it replaces, copies the new
    # ones next to this script and returns $true when something changed (the caller restarts)
    $u = Get-UpdaterSource
    Write-Host ''
    Write-Host "Downloading Nexus-Updater from GitHub ($($u.Repo))..."
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('nexus-updater-self-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp 'updater.zip'
        $headers = @{ 'User-Agent' = 'Nexus-Updater' }
        if ($env:GITHUB_TOKEN) {
            $url = "https://api.github.com/repos/$($u.Repo)/zipball/$($u.Branch)"
            $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)"
        } else {
            $url = "https://github.com/$($u.Repo)/archive/refs/heads/$($u.Branch).zip"
        }
        Invoke-WebRequest -UseBasicParsing -Uri $url -Headers $headers -OutFile $zip
        $ex = Join-Path $tmp 'x'
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $ex)
        $root = $ex
        $tops = @(Get-ChildItem -Path $ex -Directory); $loose = @(Get-ChildItem -Path $ex -File)
        if ($tops.Count -eq 1 -and $loose.Count -eq 0) { $root = $tops[0].FullName }
        if ($u.Path) { $root = Join-Path $root $u.Path }
        $newPs1 = Join-Path $root 'Nexus-Updater.ps1'
        if (-not (Test-Path $newPs1)) { throw "the download has no Nexus-Updater.ps1 (repo $($u.Repo), path '$($u.Path)')" }
        $remote = $null
        if ((Get-Content -Raw -Path $newPs1) -match '(?m)^\s*\$UpdaterVersion\s*=\s*[''"]([^''"]+)[''"]') { $remote = $Matches[1] }
        if (-not $remote) { throw "the downloaded Nexus-Updater.ps1 has no `$UpdaterVersion line" }
        $script:remoteUpdater = $remote
        $cmp = Compare-Version $remote $UpdaterVersion
        Write-Host "Nexus-Updater: this copy v$UpdaterVersion, GitHub v$remote"
        if ($DryRun) { Write-Host 'Dry run: the updater was not changed.' -ForegroundColor Yellow; return $false }
        if (-not $Yes) {
            if ($cmp -gt 0) { $q = "Update the updater to v$remote? Its old files are backed up first. (y/N)" }
            elseif ($cmp -eq 0) { $q = "You already have the latest. Put GitHub's files back anyway (fixes damaged files)? (y/N)" }
            else { $q = "Your copy is newer than GitHub's. Replace it with v$remote anyway? (y/N)" }
            $ans = Read-Host $q
            if ($ans -notmatch '^(y|yes)$') { Write-Host 'Nothing changed.'; return $false }
        } elseif ($cmp -le 0) { Write-Host 'The updater is up to date.' -ForegroundColor Green; return $false }

        # what changes: every file except git files, your list and old backups
        $rootFull = (Resolve-Path $root).Path.TrimEnd('\')
        $changes = @()
        foreach ($f in (Get-ChildItem -Path $rootFull -Recurse -File -Force)) {
            $rel = $f.FullName.Substring($rootFull.Length + 1)
            if ($rel -match '^(\.git|\.github)(\\|$)' -or $rel -match '^\.gitignore$') { continue }
            if ($rel -ieq 'my-addons.json' -or $rel -match '^updater-backups(\\|$)') { continue }
            $target = Join-Path $here $rel
            $text = $null
            if ($rel -ieq 'addons.json') { $text = Merge-AddonsJson $Config $f.FullName }
            if ((Test-Path $target) -and $null -eq $text -and (Get-FileHash $f.FullName).Hash -eq (Get-FileHash $target).Hash) { continue }
            if ((Test-Path $target) -and $null -ne $text -and (Get-Content -Raw -Path $target) -eq $text) { continue }
            $changes += [pscustomobject]@{ Rel = $rel; Src = $f.FullName; Target = $target; Text = $text }
        }
        # files the updater no longer ships (the .bat, gone since 0.8.8: the window is the way to run it)
        $gone = @()
        foreach ($rel in @('Nexus-Updater.bat')) {
            $t = Join-Path $here $rel
            if ((Test-Path $t) -and -not (Test-Path (Join-Path $rootFull $rel))) { $gone += [pscustomobject]@{ Rel = $rel; Target = $t } }
        }
        if ($changes.Count -eq 0 -and $gone.Count -eq 0) { Write-Host 'Your files already match GitHub.' -ForegroundColor Green; return $false }

        # back up what gets replaced
        $bk = Join-Path $here ('updater-backups\v{0}-{1}' -f $UpdaterVersion, (Get-Date -Format 'yyyyMMdd-HHmmss'))
        foreach ($c in @($changes) + @($gone)) {
            if (Test-Path $c.Target) {
                $b = Join-Path $bk $c.Rel
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $b) | Out-Null
                Copy-Item -Path $c.Target -Destination $b -Force
            }
        }
        foreach ($c in $changes) {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $c.Target) | Out-Null
            if ($null -ne $c.Text) { Set-Content -Path $c.Target -Value $c.Text -Encoding UTF8 }
            else {
                # a running .exe (Nexus-Updater.exe) can't be overwritten but can be renamed: move it to
                # <name>.old (removed on the next start) and put the new one in its place
                if ($c.Target -match '\.exe$' -and (Test-Path $c.Target)) {
                    $old = $c.Target + '.old'
                    Remove-Item -Force -Path $old -ErrorAction SilentlyContinue
                    try { Copy-Item -Path $c.Src -Destination $c.Target -Force }
                    catch { Move-Item -Force -Path $c.Target -Destination $old; Copy-Item -Path $c.Src -Destination $c.Target -Force }
                } else { Copy-Item -Path $c.Src -Destination $c.Target -Force }
            }
            Write-Host "  updated $($c.Rel)" -ForegroundColor Green
        }
        foreach ($g in $gone) {
            Remove-Item -Force -Path $g.Target -ErrorAction SilentlyContinue
            Write-Host "  removed $($g.Rel) (no longer used; a copy is in the backup)" -ForegroundColor Green
        }
        if (Test-Path $bk) { Write-Host "Old files: $bk" }
        Write-Host "Nexus-Updater is now v$remote." -ForegroundColor Green
        return $true
    } catch {
        Write-Host "Couldn't update the updater: $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    } finally {
        Remove-Item -Recurse -Force -Path $tmp -ErrorAction SilentlyContinue
    }
}

function Restart-Updater {
    # runs the new script in this same window with the same options (minus -SelfUpdate), then ends
    $pass = @{}
    foreach ($k in $script:startParams.Keys) { if ($k -ne 'SelfUpdate') { $pass[$k] = $script:startParams[$k] } }
    Write-Host ''
    Write-Host 'Starting the new version...' -ForegroundColor Cyan
    & (Join-Path $here 'Nexus-Updater.ps1') @pass
    exit
}

# ---- the picker ---------------------------------------------------------------------------------
function Show-Catalog {
    # every addon with a number, its state and a line on what it does; returns the list shown
    param([string[]]$mine)
    $shown = @(); $i = 0
    Write-Host ''
    foreach ($a in $cfg.addons) {
        $i++
        $shown += $a
        $ver = Get-AddonVersion (Join-Path $addonsDir $a.folder) $a.folder
        $isMine = ($mine -contains $a.name)
        $avail = Test-Available $a
        if ($isMine) { $state = 'on your list' + $(if ($ver) { " (v$ver)" } else { ', not installed' }) }
        elseif ($ver) { $state = "in Windower (v$ver), not on your list" }
        elseif (-not $avail) { $state = if ($ZipFolder) { 'no zip in that folder' } else { 'no repo yet' } }
        else { $state = '' }
        $head = ('{0,2}  {1}' -f $i, $a.name)
        if ($a.required -eq $true) { $state = if ($state) { "always installed; $state" } else { 'always installed' } }
        if ($state) { $head += "   [$state]" }
        $colour = if (-not $avail -and -not $isMine -and -not $ver) { 'DarkGray' } else { 'White' }
        Write-Host $head -ForegroundColor $colour
        foreach ($l in (Wrap-Text $a.description 74)) { Write-Host ('      ' + $l) -ForegroundColor Gray }
    }
    Write-Host ''
    return $shown
}

function Read-Selection {
    # "1,3,5-7", "a" (all you can install), "q" or blank (none) -> list of catalog entries
    param($shown, [string]$prompt)
    $in = Read-Host $prompt
    if (-not $in -or $in.Trim() -match '^(q|n|none|0)$') { return @() }
    $picked = @()
    if ($in.Trim() -match '^(a|all)$') {
        foreach ($a in $shown) { if (Test-Available $a) { $picked += $a } }
        return $picked
    }
    foreach ($tok in ($in -split '[,\s]+')) {
        if (-not $tok) { continue }
        if ($tok -match '^(\d+)-(\d+)$') {
            for ($k = [int]$Matches[1]; $k -le [int]$Matches[2]; $k++) { if ($k -ge 1 -and $k -le $shown.Count) { $picked += $shown[$k - 1] } }
        } elseif ($tok -match '^\d+$') {
            $k = [int]$tok
            if ($k -ge 1 -and $k -le $shown.Count) { $picked += $shown[$k - 1] } else { Write-Host "  (no number $k)" -ForegroundColor Yellow }
        } else {
            $e = Get-Entry $tok
            if ($e) { $picked += $e } else { Write-Host "  (don't know '$tok')" -ForegroundColor Yellow }
        }
    }
    $seen = @{}; $out = @()
    foreach ($p in $picked) { if (-not $seen.ContainsKey($p.name)) { $seen[$p.name] = $true; $out += $p } }
    return $out
}

# ---- quick check: read only each addon's main .lua --------------------------------------------
function Get-MainUrls {
    # raw links to the addon's main file: <path>/<main> first if there's a path, then <main> at the root.
    # "main" in addons.json when the file isn't <folder>.lua (raw links are case-sensitive: attainment.lua)
    param($a)
    $branch = if ($cfg.branch) { $cfg.branch } else { 'main' }
    $main = if ($a.main) { [string]$a.main } else { $a.folder + '.lua' }
    $base = "https://raw.githubusercontent.com/$($a.repo)/$branch/"
    $urls = @()
    if ($a.path) { $urls += $base + ([string]$a.path).Trim('/') + '/' + $main }
    $urls += $base + $main
    return ,$urls
}

function Get-CheckSpec {
    # what the quick check reads for an addon: its main file's raw links and the version line
    param($a)
    $branch = if ($cfg.branch) { [string]$cfg.branch } else { 'main' }
    return [pscustomobject]@{ Name = $a.name; Repo = [string]$a.repo; Branch = $branch; Urls = (Get-MainUrls $a); Pattern = '_addon\.version\s*=\s*[''"]([^''"]+)[''"]' }
}

# runs in its own runspace (no access to this script's functions). Asks GitHub's API for the repo's latest
# commit (cached there for 1 minute, not raw's 5; a "304 not modified" with the saved ETag doesn't count
# against the 60-an-hour limit). Unchanged commit -> 'unchanged'. New commit -> reads the main file AT that
# commit (its own address, so never stale) -> 'fetched'. If the API can't be used (limit reached, offline),
# falls back to the raw file on the branch, which can lag a push by 5 minutes ('fetched' / 'unchanged' too).
$quickCheckScript = {
    param([string[]]$urls, [string]$cachedUrl, [string]$etag, [string]$token, [string]$pattern,
          [string]$repo, [string]$branch, [string]$cachedSha, [string]$apiEtag, [string]$cachedVersion)
    $ErrorActionPreference = 'Stop'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    function Code($err) { $c = 0; try { $c = [int]$err.Exception.Response.StatusCode } catch { }; return $c }
    function Tag($r) { $e = $null; try { $e = (@($r.Headers['ETag']) -join '') } catch { }; return $e }
    $order = @(); if ($cachedUrl) { $order += $cachedUrl }
    foreach ($u in $urls) { if ($order -notcontains $u) { $order += $u } }

    # 1. the API: which commit is the branch on?
    if ($repo -and $branch) {
        $h = @{ 'User-Agent' = 'Nexus-Updater' }
        if ($token) { $h['Authorization'] = "Bearer $token" }
        if ($apiEtag -and $cachedSha -and $cachedVersion) { $h['If-None-Match'] = $apiEtag }
        $sha = $null; $newApiTag = $null; $apiAnswered = $false
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri "https://api.github.com/repos/$repo/commits/$branch" -Headers $h -TimeoutSec 15
            if ([string]$r.Content -match '"sha"\s*:\s*"([0-9a-f]{40})"') { $sha = $Matches[1]; $newApiTag = Tag $r; $apiAnswered = $true }
        } catch {
            if ((Code $_) -eq 304) {
                return [pscustomobject]@{ Status = 'unchanged'; Via = 'api'; Url = $cachedUrl; ETag = $etag; Version = $null; Sha = $cachedSha; ApiETag = $apiEtag }
            }
        }
        if ($apiAnswered) {
            if ($sha -eq $cachedSha -and $cachedVersion) {
                return [pscustomobject]@{ Status = 'unchanged'; Via = 'api'; Url = $cachedUrl; ETag = $etag; Version = $null; Sha = $sha; ApiETag = $newApiTag }
            }
            $prefix = "https://raw.githubusercontent.com/$repo/$branch/"
            foreach ($u in $order) {
                if (-not $u.StartsWith($prefix)) { continue }
                $at = "https://raw.githubusercontent.com/$repo/$sha/" + $u.Substring($prefix.Length)
                try {
                    $r = Invoke-WebRequest -UseBasicParsing -Uri $at -Headers @{ 'User-Agent' = 'Nexus-Updater' } -TimeoutSec 15
                    if ([string]$r.Content -match $pattern) {
                        return [pscustomobject]@{ Status = 'fetched'; Via = 'api'; Url = $u; ETag = (Tag $r); Version = $Matches[1]; Sha = $sha; ApiETag = $newApiTag }
                    }
                } catch { }
            }
        }
    }

    # 2. fallback: the raw file on the branch (can lag a push by up to 5 minutes)
    foreach ($u in $order) {
        $h = @{ 'User-Agent' = 'Nexus-Updater' }
        if ($token) { $h['Authorization'] = "token $token" }
        if ($etag -and $u -eq $cachedUrl) { $h['If-None-Match'] = $etag }
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri $u -Headers $h -TimeoutSec 15
            if ([string]$r.Content -match $pattern) {
                return [pscustomobject]@{ Status = 'fetched'; Via = 'raw'; Url = $u; ETag = (Tag $r); Version = $Matches[1]; Sha = $null; ApiETag = $null }
            }
        } catch {
            if ((Code $_) -eq 304) { return [pscustomobject]@{ Status = 'unchanged'; Via = 'raw'; Url = $u; ETag = $etag; Version = $null; Sha = $null; ApiETag = $null } }
        }
    }
    return [pscustomobject]@{ Status = 'error'; Via = ''; Url = $null; ETag = $null; Version = $null; Sha = $null; ApiETag = $null }
}

function Invoke-QuickChecks {
    # checks all the given specs (Get-CheckSpec / Get-UpdaterSpec) at the same time; returns
    # @{ name = result } and updates the memory
    param($specs)
    $out = @{}
    $specs = @($specs)
    if ($specs.Count -eq 0) { return $out }
    $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Min(8, $specs.Count))
    $pool.Open()
    $jobs = @()
    try {
        foreach ($a in $specs) {
            $c = $script:remoteCache[$a.Name]
            $cUrl = if ($c) { [string]$c.url } else { '' }
            $cTag = if ($c -and $c.version) { [string]$c.etag } else { '' }
            $cSha = if ($c -and $c.sha) { [string]$c.sha } else { '' }
            $cApi = if ($c -and $c.apietag) { [string]$c.apietag } else { '' }
            $cVer = if ($c -and $c.version) { [string]$c.version } else { '' }
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($quickCheckScript.ToString()).AddArgument([string[]]$a.Urls).AddArgument($cUrl).AddArgument($cTag).AddArgument([string]$env:GITHUB_TOKEN).AddArgument([string]$a.Pattern).AddArgument([string]$a.Repo).AddArgument([string]$a.Branch).AddArgument($cSha).AddArgument($cApi).AddArgument($cVer)
            $jobs += [pscustomobject]@{ Name = $a.Name; PS = $ps; Handle = $ps.BeginInvoke() }
        }
        foreach ($j in $jobs) {
            $res = $null
            try { $r = @($j.PS.EndInvoke($j.Handle)); if ($r.Count -gt 0) { $res = $r[$r.Count - 1] } } catch { }
            $j.PS.Dispose()
            $out[$j.Name] = $res
            if ($res -and $res.Status -eq 'fetched') {
                $script:remoteCache[$j.Name] = [pscustomobject]@{ url = $res.Url; etag = $res.ETag; version = $res.Version; sha = $res.Sha; apietag = $res.ApiETag }
            } elseif ($res -and $res.Status -eq 'unchanged' -and $res.Via -eq 'api' -and $script:remoteCache[$j.Name]) {
                $old = $script:remoteCache[$j.Name]
                $script:remoteCache[$j.Name] = [pscustomobject]@{ url = $old.url; etag = $old.etag; version = $old.version; sha = $res.Sha; apietag = $res.ApiETag }
            }
        }
    } finally { $pool.Close(); $pool.Dispose() }
    return $out
}

function Get-QuickVersion {
    # the version GitHub has for this name according to the quick check, or $null (then download to check)
    param([string]$name, $quick)
    if (-not $quick) { return $null }
    $q = $quick[$name]
    if (-not $q) { return $null }
    if ($q.Status -eq 'fetched') { return $q.Version }
    if ($q.Status -eq 'unchanged' -and $script:remoteCache[$name]) { return [string]$script:remoteCache[$name].version }
    return $null
}

# ---- backups ------------------------------------------------------------------------------------
function Get-BackupLine {
    if ($script:backupsOff) { return 'Backups: OFF (old versions are not saved before an update)' }
    return ('Backups: ' + $script:backupDir)
}

function Set-Backups {
    # 'off', 'on', 'default', or a folder; returns $true when it changed something
    param([string]$v)
    $v = $v.Trim().Trim('"')
    if ($v -ieq 'off' -or $v -ieq 'none' -or $v -ieq 'no') { $script:backupsOff = $true }
    elseif ($v -ieq 'on' -or $v -ieq 'yes') { $script:backupsOff = $false }
    elseif ($v -ieq 'default') { $script:customBackup = $null; $script:backupsOff = $false }
    elseif ($v) {
        if ($v -match '^[A-Za-z]:$') { $v += '\' }
        if (-not [IO.Path]::IsPathRooted($v)) { Write-Host "Give a full path (like D:\FFXI\addon-backups), not '$v'." -ForegroundColor Yellow; return $false }
        try { New-Item -ItemType Directory -Force -Path $v | Out-Null }
        catch { Write-Host "Can't use that folder: $($_.Exception.Message)" -ForegroundColor Yellow; return $false }
        $full = (Resolve-Path $v).Path
        if ($win -and $full.TrimEnd('\') -ieq (Join-Path $win 'addon-backups').TrimEnd('\')) { $script:customBackup = $null } else { $script:customBackup = $full }
        $script:backupsOff = $false
    } else { return $false }
    if ($win) { Set-Windower $win }
    return $true
}

# ---- install / update the given addons ---------------------------------------------------------
function Invoke-Install {
    param($entries, [bool]$updateOnly)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('nexus-updater-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    $plan = @(); $rows = @(); $done = @()
    try {
        # 0. quick check (GitHub only): read just the main .lua of each installed addon, plus the
        #    updater's own file, all at once
        $quick = $null
        $toCheck = @()
        if (-not $ZipFolder -and -not $FullCheck) {
            $toCheck = @($entries | Where-Object { (Test-Available $_) -and (Get-AddonVersion (Join-Path $addonsDir $_.folder) $_.folder) })
        }
        $specs = @($toCheck | ForEach-Object { Get-CheckSpec $_ })
        $withUpdater = (-not $ZipFolder -and -not $NoSelfCheck)
        if ($withUpdater) { $specs += Get-UpdaterSpec }
        if ($specs.Count -gt 0) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $quick = Invoke-QuickChecks $specs
            if ($withUpdater) { $script:remoteUpdater = Get-QuickVersion $UpdaterKey $quick }
            if ($toCheck.Count -gt 0) {
                $mineQ = @($toCheck | ForEach-Object { $quick[$_.name] })
                $nU = @($mineQ | Where-Object { $_ -and $_.Status -eq 'unchanged' }).Count
                $nF = @($mineQ | Where-Object { $_ -and $_.Status -eq 'fetched' }).Count
                $nE = $toCheck.Count - $nU - $nF
                $msg = "Quick check: $($toCheck.Count) addon(s) in {0:N1} s ($nU unchanged since last time, $nF read" -f $sw.Elapsed.TotalSeconds
                $nR = @($mineQ | Where-Object { $_ -and $_.Via -eq 'raw' }).Count
                if ($nR -gt 0) { $msg += ", $nR via raw files because GitHub's API didn't answer: those can lag a push by 5 minutes" }
                if ($nE -gt 0) { $msg += ", $nE couldn't be read and will be downloaded to check" }
                Write-Host ($msg + ')') -ForegroundColor DarkGray
            }
            Save-Cache
        }

        # 1. fetch each new copy (only when it may be newer) and compare versions
        foreach ($a in $entries) {
            $installed = Join-Path $addonsDir $a.folder
            $oldv = Get-AddonVersion $installed $a.folder
            $qv = Get-QuickVersion $a.name $quick
            if ($qv -and $oldv -and (Compare-Version $qv $oldv) -le 0) {
                $rows += [pscustomobject]@{ Addon = $a.name; Installed = $oldv; Latest = $qv; Status = 'up to date' }
                continue
            }
            if (-not (Test-Available $a)) {
                $rows += [pscustomobject]@{ Addon = $a.name; Installed = $oldv; Latest = '-'; Status = $(if ($ZipFolder) { 'no zip in that folder' } else { 'no repo yet' }) }
                continue
            }
            try { $src = Get-Source $a $tmp }
            catch {
                $rows += [pscustomobject]@{ Addon = $a.name; Installed = $oldv; Latest = '?'; Status = 'could not fetch: ' + $_.Exception.Message }
                continue
            }
            if (-not $src) { continue }
            $newv = Get-AddonVersion $src $a.folder
            if (-not $newv) { $rows += [pscustomobject]@{ Addon = $a.name; Installed = $oldv; Latest = '?'; Status = 'no _addon.version in the new copy' }; continue }
            if ($oldv) {
                if ((Compare-Version $newv $oldv) -le 0) { $rows += [pscustomobject]@{ Addon = $a.name; Installed = $oldv; Latest = $newv; Status = 'up to date' }; continue }
                $what = 'update'
            } else { $what = 'install' }
            $plan += [pscustomobject]@{ A = $a; Src = $src; Old = $oldv; New = $newv; What = $what }
            $rows += [pscustomobject]@{ Addon = $a.name; Installed = $oldv; Latest = $newv; Status = "will $what" }
        }
        Write-Host ''
        # the updater's own version above the addon list (yellow when GitHub has a newer one)
        if ($withUpdater) { Show-UpdaterLine $script:remoteUpdater }
        $rows | Format-Table -AutoSize | Out-Host
        if ($plan.Count -eq 0) { Write-Host 'Nothing to do.'; return @() }

        # 2. ask, then apply
        if ($DryRun) { Write-Host 'Dry run: nothing was changed.' -ForegroundColor Yellow; return @() }
        if (-not $Yes) {
            $ans = Read-Host $(if ($backupsOff) { 'Do it now? Backups are OFF: old versions are not saved. (y/N)' } else { 'Do it now? Old versions are backed up first. (y/N)' })
            if ($ans -notmatch '^(y|yes)$') { Write-Host 'Nothing changed.'; return @() }
        }
        foreach ($p in $plan) {
            $a = $p.A
            $installed = Join-Path $addonsDir $a.folder
            if ((Test-Path $installed) -and -not $backupsOff) {
                New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
                $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
                $bk = Join-Path $backupDir ("{0}-{1}-{2}.zip" -f $a.folder, $(if ($p.Old) { $p.Old } else { 'old' }), $stamp)
                [System.IO.Compression.ZipFile]::CreateFromDirectory($installed, $bk, [System.IO.Compression.CompressionLevel]::Optimal, $true)
            }
            New-Item -ItemType Directory -Force -Path $installed | Out-Null
            $notes = Copy-Addon $p.Src $installed
            foreach ($n in $notes) { Write-Host "  $($a.name): $n" -ForegroundColor Yellow }
            # a nui addon needs its own DLL built once
            if ((Test-Path (Join-Path $installed 'plugin')) -and -not (Get-ChildItem -Path (Join-Path $installed 'libs') -Filter '*.dll' -ErrorAction SilentlyContinue)) {
                Write-Host "  $($a.name): needs its DLL built once (plugin\build.bat, see its README). Until then it uses its plain text fallback." -ForegroundColor Yellow
            }
            $past = if ($p.What -eq 'install') { 'installed' } else { 'updated' }
            Write-Host "  $($a.name): $past $($p.New)" -ForegroundColor Green
            $done += $a.name
        }
        Write-Host ''
        Write-Host (Get-BackupLine)
        Write-Host 'In game: load new ones with //lua load <folder>, and reload updated ones with //nx reload all (or //lua r <folder>).'
        return $done
    } finally {
        Remove-Item -Recurse -Force -Path $tmp -ErrorAction SilentlyContinue
    }
}

function Warn-Conflicts {
    param([string[]]$names)
    foreach ($n in $names) {
        $a = Get-Entry $n
        foreach ($c in @($a.conflicts)) {
            if ($c -and ($names -contains $c)) { Write-Host "  Note: $n and $c do the same job; run only one of them in game." -ForegroundColor Yellow }
        }
    }
}

# ---- flows --------------------------------------------------------------------------------------
function Add-Flow {
    param([string[]]$mine)
    $shown = Show-Catalog $mine
    Write-Host 'Pick the addons to add: numbers like 1,3,5-7, a name, "a" for everything available, or Enter for none.'
    $sel = @(Read-Selection $shown 'Add')
    $sel = @($sel | Where-Object { $mine -notcontains $_.name })
    $sel = @(Add-Required $sel $mine)
    if ($sel.Count -eq 0) { Write-Host 'Nothing added.'; return $mine }
    Warn-Conflicts (@($mine) + @($sel | ForEach-Object { $_.name }))
    $ok = @(Invoke-Install $sel $false)
    # an addon goes on the list once it is installed (or already was)
    $new = @($mine)
    foreach ($s in $sel) {
        $ver = Get-AddonVersion (Join-Path $addonsDir $s.folder) $s.folder
        if ($ok -contains $s.name -or $ver) { $new += $s.name }
    }
    $new = @($new | Sort-Object -Unique)
    Save-Mine $new
    return $new
}

function Update-Flow {
    param([string[]]$mine)
    $entries = @(); foreach ($n in $mine) { $e = Get-Entry $n; if ($e) { $entries += $e } }
    if ($entries.Count -eq 0) { Write-Host 'Your list is empty. Use "Add more addons".'; return }
    Write-Host ''
    Write-Host ('Checking ' + $entries.Count + ' addon(s)...')
    [void](Invoke-Install $entries $true)
}

function Remove-Flow {
    param([string[]]$mine)
    if ($mine.Count -eq 0) { Write-Host 'Your list is empty.'; return $mine }
    $i = 0; foreach ($n in $mine) { $i++; Write-Host ('{0,2}  {1}' -f $i, $n) }
    $in = Read-Host 'Stop managing which? (numbers or names, Enter for none; this only changes the list, no files are deleted)'
    if (-not $in) { return $mine }
    $drop = @()
    $keep = @(); foreach ($a in $cfg.addons) { if ($a.required -eq $true) { $keep += $a.name } }
    foreach ($tok in ($in -split '[,\s]+')) {
        if ($tok -match '^\d+$' -and [int]$tok -ge 1 -and [int]$tok -le $mine.Count) { $drop += $mine[[int]$tok - 1] }
        else { $e = Get-Entry $tok; if ($e) { $drop += $e.name } }
    }
    foreach ($k in $keep) { if ($drop -contains $k) { Write-Host "  $k is always installed, so it stays on the list." -ForegroundColor Yellow } }
    $drop = @($drop | Where-Object { $keep -notcontains $_ })
    $new = @($mine | Where-Object { $drop -notcontains $_ })
    Save-Mine $new
    Write-Host ('Removed from the list: ' + ($drop -join ', '))
    return $new
}

# ---- for Nexus-Updater.exe ----------------------------------------------------------------------
function Write-Status {
    # one line, "NXU-STATUS " + JSON, with everything the window shows: never asks anything
    $mine = @(Load-Mine)
    $quick = $null
    if (-not $ZipFolder) {
        $specs = @($cfg.addons | Where-Object { Test-Available $_ } | ForEach-Object { Get-CheckSpec $_ })
        if (-not $NoSelfCheck) { $specs += Get-UpdaterSpec }
        $quick = Invoke-QuickChecks $specs
        Save-Cache
    }
    $list = @()
    foreach ($a in $cfg.addons) {
        $inst = $null
        if ($addonsDir) { $inst = Get-AddonVersion (Join-Path $addonsDir $a.folder) $a.folder }
        $q = if ($quick) { $quick[$a.name] } else { $null }
        $list += [pscustomobject]@{
            name = [string]$a.name; folder = [string]$a.folder; description = [string]$a.description
            required = ($a.required -eq $true); available = [bool](Test-Available $a)
            mine = ($mine -contains $a.name); installed = $inst; latest = (Get-QuickVersion $a.name $quick)
            via = $(if ($q) { [string]$q.Via } else { '' }); conflicts = @($a.conflicts | Where-Object { $_ })
        }
    }
    $o = [pscustomobject]@{
        version = $UpdaterVersion; latestUpdater = $(if ($quick) { Get-QuickVersion $UpdaterKey $quick } else { $null })
        windower = $win; first = (-not (Test-Path $statePath)); zip = [bool]$ZipFolder; addons = $list
        backupsOff = [bool]$backupsOff; backups = $backupDir; backupsCustom = [bool]$customBackup
        backupsDefault = $(if ($win) { Join-Path $win 'addon-backups' } else { $null })
    }
    Write-Output ('NXU-STATUS ' + ($o | ConvertTo-Json -Depth 5 -Compress))
}

# ---- main ---------------------------------------------------------------------------------------
if ($Status) { Write-Status; return }
Write-Host ''
Write-Host "Nexus-Updater v$UpdaterVersion" -ForegroundColor Cyan
Write-Host "Windower: $win"
Write-Host "Addons install into: $addonsDir\<addon folder>"
Write-Host (Get-BackupLine)
if ($ZipFolder) { Write-Host "Source:   zips in $ZipFolder" } else { Write-Host 'Source:   GitHub (repos in addons.json)' }
if ($DryRun) { Write-Host 'DRY RUN: nothing will be changed.' -ForegroundColor Yellow }

# the updater itself: -SelfUpdate does only that; otherwise a quick check (not with zips, or -NoSelfCheck)
if ($SelfUpdate) {
    if (Invoke-SelfUpdate) { Write-Host 'Start Nexus-Updater again to use it.' }
    return
}
# (after $first: the check saves my-addons.json, which would make a first run look like a later one)
$first = -not (Test-Path $statePath)
if (-not $NoSelfCheck -and -not $ZipFolder) { Test-UpdaterUpdate }
$mine = @(Load-Mine)
# remember the Windower folder you chose
if (-not $DryRun -and -not $List -and (-not $state -or [string]$state.windower -ne $win)) { Save-Mine $mine }

# the always-installed addons (Nexus) are on the list from the start
if (-not $first -and -not $List) {
    $req = @(); foreach ($a in $cfg.addons) { if ($a.required -eq $true -and ($mine -notcontains $a.name)) { $req += $a.name } }
    if ($req.Count -gt 0) { $mine = @($mine) + $req; if (-not $DryRun) { Save-Mine $mine } }
}

if ($List) { [void](Show-Catalog $mine); return }

# -Backups (the window's Backups row, or by hand): change where old versions go, or switch them off / on
if ($BackupsGiven) {
    if ((Set-Backups $Backups) -and -not $DryRun) { Save-Mine $mine }
    Write-Host (Get-BackupLine)
    return
}

# -Set (Nexus-Updater.exe's Install / update button): the list becomes exactly these, each installed or updated
if ($SetGiven) {
    $sel = @(); foreach ($n in $Set) { $e = Get-Entry $n; if ($e) { $sel += $e } else { Write-Host "Don't know '$n'." -ForegroundColor Yellow } }
    $sel = @(Add-Required $sel @())
    $names = @($sel | ForEach-Object { $_.name })
    Warn-Conflicts $names
    $dropped = @($mine | Where-Object { $names -notcontains $_ })
    Write-Host ''
    Write-Host ('Checking ' + $sel.Count + ' addon(s)...')
    $ok = @(Invoke-Install $sel $false)
    $new = @(); foreach ($s in $sel) { if ($ok -contains $s.name -or (Get-AddonVersion (Join-Path $addonsDir $s.folder) $s.folder)) { $new += $s.name } }
    if (-not $DryRun) {
        Save-Mine $new
        if ($dropped.Count -gt 0) { Write-Host ('No longer on your list (files left as they are): ' + ($dropped -join ', ')) }
    }
    return
}

if ($Add.Count -gt 0) {
    $sel = @(); foreach ($n in $Add) { $e = Get-Entry $n; if ($e) { $sel += $e } else { Write-Host "Don't know '$n'." -ForegroundColor Yellow } }
    $sel = @(Add-Required $sel $mine)
    if ($sel.Count -gt 0) {
        $ok = @(Invoke-Install $sel $false)
        $new = @($mine); foreach ($s in $sel) { if ($ok -contains $s.name -or (Get-AddonVersion (Join-Path $addonsDir $s.folder) $s.folder)) { $new += $s.name } }
        if (-not $DryRun) { Save-Mine $new }
    }
    return
}
if ($Update) { Update-Flow $mine; return }

if ($first -or $mine.Count -eq 0) {
    Write-Host ''
    Write-Host 'Pick the addons you want. Only those are installed, plus Nexus, which is always installed.' -ForegroundColor Cyan
    $mine = @(Add-Flow $mine)
}

while ($true) {
    Write-Host ''
    Write-Host 'What now?' -ForegroundColor Cyan
    Write-Host '  1) Update my addons'
    Write-Host '  2) Add more addons'
    Write-Host '  3) Stop managing an addon'
    Write-Host '  4) Change my Windower folder'
    Write-Host ('  5) Backups (now: ' + $(if ($backupsOff) { 'OFF' } else { $backupDir }) + ')')
    $uLine = '  U) Update Nexus-Updater itself'
    if ($remoteUpdater -and (Compare-Version $remoteUpdater $UpdaterVersion) -gt 0) { Write-Host ($uLine + " (v$remoteUpdater available)") -ForegroundColor Yellow }
    else { Write-Host $uLine }
    Write-Host '  Q) Quit'
    $c = Read-Host 'Choice'
    if ($c -match '^\s*1') { Update-Flow $mine }
    elseif ($c -match '^\s*2') { $mine = @(Add-Flow $mine) }
    elseif ($c -match '^\s*3') { $mine = @(Remove-Flow $mine) }
    elseif ($c -match '^\s*4') {
        $w = Resolve-Windower (Pick-Folder $win)
        if ($w) { Set-Windower $w; Save-Mine $mine; Write-Host "Windower folder: $w"; Write-Host "Addons install into: $addonsDir\<addon folder>" }
        else { Write-Host 'No change (that folder has no addons folder inside it).' -ForegroundColor Yellow }
    }
    elseif ($c -match '^\s*5') {
        Write-Host (Get-BackupLine)
        $b = Read-Host 'Type a folder, "off" (no backups), "on", "default" (Windower4\addon-backups), or Enter to pick a folder in a window'
        if (-not $b) { $b = Pick-Folder $backupDir 'Choose where to save addon backups (old versions are zipped there before an update)' $true }
        if ($b -and (Set-Backups $b)) { Save-Mine $mine }
        Write-Host (Get-BackupLine)
    }
    elseif ($c -match '^\s*[uU]') { if (Invoke-SelfUpdate) { Restart-Updater } }
    elseif ($c -match '^\s*[qQ]' -or -not $c) { break }
}
