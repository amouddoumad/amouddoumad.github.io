# register_carrier.ps1 — (re-)registers the mad-arrivals local carrier:
# every 2 hours, anchored to local :05, aligned with the GitHub-side slots.
# Idempotent — safe to run repeatedly; it reuses/overwrites the same task.
# Runs only while the user session exists (screen lock is fine; sleep is
# caught up by StartWhenAvailable on wake).
# Removal if ever wanted:  Unregister-ScheduledTask -TaskName 'mad-arrivals-refresh' -Confirm:$false
$ErrorActionPreference = 'Stop'

if (-not (Test-Path 'C:\mad-refresh\tools\local_refresh.ps1')) {
  throw 'Run first:  git clone https://github.com/amouddoumad/amouddoumad.github.io.git C:\mad-refresh'
}

$action  = New-ScheduledTaskAction -Execute 'powershell.exe' `
  -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\mad-refresh\tools\local_refresh.ps1'
# first fire tomorrow local 00:05, then every 2 h; a missed anchor fires on wake
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).Date.AddDays(1).AddMinutes(5) `
  -RepetitionInterval (New-TimeSpan -Hours 2)
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 45)

Register-ScheduledTask -TaskName 'mad-arrivals-refresh' -Action $action `
  -Trigger $trigger -Settings $settings -Force `
  -Description 'Push data.json to amouddoumad.github.io every 2h (local carrier while GitHub''s schedule under-fires; HANDOFF §9)' |
  Out-Host
