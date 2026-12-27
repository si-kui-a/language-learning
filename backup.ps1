# backup.ps1 -- deutsch-weg daily git backup: add -> commit -> backup ref
# Scheduled task: DeutschWeg_Backup (daily 03:10, runs as current user)
# Static site, no PII, no encryption step needed (contrast: intel-pusher backup.sh).
# Success/failure judged by git push exit code, NOT by output presence
# (git push writes ref updates to stderr even on success).
# logs/ is gitignored to avoid a log-write -> commit -> push feedback loop.
# ASCII-only strings per governance (PS 5.1 encoding safety).

$ErrorActionPreference = 'Continue'
$repo = $PSScriptRoot
$logDir = Join-Path $repo 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$log = Join-Path $logDir 'backup.log'
$errLog = Join-Path $logDir 'backup_errors.log'

Set-Location $repo
$ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

git add -A 2>&1 | Out-Null
# commit exits nonzero when there is nothing to commit; that is expected on
# no-change days and must not abort the script (push still verifies remote).
git commit -m "auto backup $ts" 2>&1 | Out-Null

$branch = (git branch --show-current 2>$null).Trim()
if ([string]::IsNullOrWhiteSpace($branch)) { $branch = 'unknown' }
if ($branch -eq 'main' -or $branch -eq 'master') {
    $pushRef = "HEAD:refs/heads/auto-backup/deutsch-weg-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"
} else {
    $pushRef = $branch
}
$pushOutput = (git push origin $pushRef 2>&1 | Out-String).Trim()
$pushExit = $LASTEXITCODE
$sha = git rev-parse --short HEAD 2>$null
if ($null -eq $sha) { $sha = 'unknown' }

if ($pushExit -eq 0) {
    Add-Content -Path $log -Value "[$ts] OK commit=$sha"
    # Prune: keep only the newest $keepBackups auto-backup refs, otherwise one
    # branch per day accumulates forever. Names embed yyyyMMdd-HHmmss, so a
    # plain name sort is chronological. Prune failure never fails the backup.
    if ($branch -eq 'main' -or $branch -eq 'master') {
        $keepBackups = 7
        $pattern = 'refs/heads/auto-backup/deutsch-weg-*'
        $refs = @(git ls-remote --heads origin $pattern 2>$null |
            ForEach-Object { ($_ -split "`t")[1] } |
            Where-Object { $_ -match '^refs/heads/auto-backup/deutsch-weg-\d{8}-\d{6}$' } |
            Sort-Object)
        if ($refs.Count -gt $keepBackups) {
            $old = $refs[0..($refs.Count - $keepBackups - 1)]
            $delArgs = $old | ForEach-Object { ":$_" }
            $delOut = (git push origin @delArgs 2>&1 | Out-String).Trim()
            if ($LASTEXITCODE -eq 0) {
                Add-Content -Path $log -Value "[$ts] PRUNED $($old.Count) old auto-backup refs"
            } else {
                Add-Content -Path $errLog -Value "[$ts] PRUNE FAIL"
                Add-Content -Path $errLog -Value $delOut
            }
        }
    }
} else {
    Add-Content -Path $log -Value "[$ts] FAIL commit=$sha"
    Add-Content -Path $errLog -Value "[$ts] FAIL commit=$sha"
    Add-Content -Path $errLog -Value $pushOutput
    exit 1
}
