# بيسجّل مهمة أسبوعية في Windows Task Scheduler لتشغيل الأرشفة.
# شغّله مرة واحدة من PowerShell (من غير أدمن، المهمة بتشتغل باسم حسابك):
#   .\schedule_archive.ps1                 # كل أحد 03:00، أرشفة الأقدم من 7 أيام
#   .\schedule_archive.ps1 -Day Saturday -Time 02:00 -Days 5
#
# قبلها لازم تحط المتغيرات على مستوى حسابك (مرة واحدة)، وتقفل وتفتح PowerShell:
#   [Environment]::SetEnvironmentVariable("SUPABASE_URL","https://xxxx.supabase.co","User")
#   [Environment]::SetEnvironmentVariable("SUPABASE_SERVICE_KEY","<service_role key>","User")
param(
  [string]$Day = "Sunday",
  [string]$Time = "03:00",
  [int]$Days = 7
)
$py = & python -c "import sys; print(sys.executable)"
$script = Join-Path $PSScriptRoot "archive_to_sqlserver.py"
$action = New-ScheduledTaskAction -Execute $py -Argument "`"$script`" --days $Days" -WorkingDirectory $PSScriptRoot
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $Day -At $Time
# StartWhenAvailable: لو الجهاز كان مقفول وقت المهمة، تشتغل أول ما يفتح
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 2)
Register-ScheduledTask -TaskName "OrderChecker-Archive" -Action $action -Trigger $trigger `
  -Settings $settings -Description "Archive old Supabase orders to SQL Server" -Force
Write-Host "تمام. المهمة: OrderChecker-Archive ($Day $Time). السجل: $PSScriptRoot\archive.log"
