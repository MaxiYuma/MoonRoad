# Run as the original user, after disconnecting and exiting NovaLink through tray.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
try {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if(([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Run as original ordinary user.'}
    if(@(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue).Count -ne 0){throw 'Close NovaLink and MoonRoad through tray first.'}
    $source=Join-Path $env:APPDATA 'NovaLink\NovaLink'
    $parent=Split-Path -Parent $source
    foreach($d in @($env:APPDATA,$parent,$source)){$i=Get-Item -LiteralPath $d -Force;if(!$i.PSIsContainer -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected source directory.'}}
    $backup=Join-Path $parent ('NovaLink_PreMoonRoad_'+[Guid]::NewGuid().ToString('N'))
    $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:'+ $identity.User.Value +'D:P(A;OICI;FA;;;'+$identity.User.Value+')(A;OICI;FA;;;SY)')
    [void][IO.Directory]::CreateDirectory($backup,$acl)
    $records=@(foreach($i in Get-ChildItem -LiteralPath $source -Force){
        if($i.PSIsContainer -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected data layout; preserve original and stop.'}
        $d=Join-Path $backup $i.Name
        $h=(Get-FileHash -LiteralPath $i.FullName -Algorithm SHA256).Hash
        [IO.File]::Copy($i.FullName,$d,$false)
        if((Get-FileHash -LiteralPath $d -Algorithm SHA256).Hash -cne $h -or (Get-FileHash -LiteralPath $i.FullName -Algorithm SHA256).Hash -cne $h){throw 'Data changed during backup.'}
        [pscustomobject]@{name=$i.Name;sha256=$h;length=$i.Length}
    })
    if(!($records.name -contains 'flutter_secure_storage.dat')){throw 'Expected secure storage absent.'}
    if(@(Get-Process -Name NovaLink,MoonRoad -ErrorAction SilentlyContinue).Count -ne 0){throw 'A client started during backup.'}
    [IO.File]::WriteAllText((Join-Path $backup 'backup-inventory.json'),(ConvertTo-Json -InputObject $records -Depth 4),[Text.UTF8Encoding]::new($false))
    Write-Host 'PASS: NOVALINK USER DATA PRESERVED' -ForegroundColor Green;Write-Host ('Backup: '+$backup)
    exit 0
}catch{Write-Error $_.Exception.Message -ErrorAction Continue;exit 1}
