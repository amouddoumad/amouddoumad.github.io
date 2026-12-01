# local_refresh.ps1 — local carrier for the mad-arrivals pipeline.
#
# Why this exists: GitHub's Actions scheduler is the only writer's clock, and
# it cannot be relied on — measured Nov 2026 ~3.5 delivered events/day at a
# 48/day cron, and on 2026-12-01 it delivered ZERO across six consecutive
# slots, freezing the board for hours. This task, registered by
# register_carrier.ps1, runs every 2 hours on the owner's machine and pushes a
# normal "data: refresh arrivals" commit whenever data.json actually changed.
# The GitHub schedule (two offset streams, looping jobs) stays as the fallback
# for hours when this machine is off. If the owner ever pastes the PAT into
# the cron-job.org pinger (HANDOFF §9), that becomes a third starter.
#
# Operates ONLY on its own throwaway clone C:\mad-refresh, hard-synced from
# origin at the start of every run, so it can never clobber hand edits and
# never touches the development working tree. Log: C:\mad-refresh\carrier.log.
$ErrorActionPreference = 'Continue'
$env:GIT_TERMINAL_PROMPT = '0'   # credentials come from Windows Credential Manager; never wait
$log = 'C:\mad-refresh\carrier.log'
Set-Location 'C:\mad-refresh'

git fetch -q origin main
git reset -q --hard origin/main   # the clone is disposable; newest remote always wins
python scrape.py                  # writes data.json in this directory
$scraped = ($LASTEXITCODE -eq 0)

$pushed = $false
if ($scraped -and (git status --porcelain data.json)) {
  git add data.json
  git commit -q -m "data: refresh arrivals"
  git pull -q --rebase origin main
  if ($LASTEXITCODE -ne 0) {
    # CI beat us with a newer commit — theirs is fresher, keep the loop alive
    git rebase --abort
  } else {
    git push -q origin main
    $pushed = ($LASTEXITCODE -eq 0)
  }
}
Add-Content $log ("{0} scraped={1} pushed={2}" -f (Get-Date -Format s), $scraped, $pushed)
