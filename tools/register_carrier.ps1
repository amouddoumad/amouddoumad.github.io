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
# Anchor to the NEXT even-hour :05 from now (not midnight — a midnight anchor
# meant 2026-12-01 evening had no slots at all and the carrier sat idle for
# hours, which the owner rightly called out), then every 2 h; a missed anchor
# fires on wake via StartWhenAvailable.
$now  = Get-Date
$h    = if ($now.Hour % 2 -eq 0) { $now.Hour } else { $now.Hour + 1 }
$start = $now.Date.AddHours($h).AddMinutes(5)
if ($start -le $now) { $start = $start.AddHours(2) }
$trigger = New-ScheduledTaskTrigger -Once -At $start `
  -RepetitionInterval (New-TimeSpan -Hours 2)
# -WakeToRun: pull a sleeping laptop (on AC) out of sleep for the 00:05 slot, so
# the new day is published before the overnight window can mislabel it (owner
# report 2026-12-11). A fully powered-off laptop cannot be woken — GitHub's
# overnight schedule runs are the backup there.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -WakeToRun `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 45)

Register-ScheduledTask -TaskName 'mad-arrivals-refresh' -Action $action `
  -Trigger $trigger -Settings $settings -Force `
  -Description 'Push data.json to amouddoumad.github.io every 2h (local carrier while GitHub''s schedule under-fires; HANDOFF §9)' |
  Out-Host
