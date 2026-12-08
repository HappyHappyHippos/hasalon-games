# Packs this folder into the zip that Oracle's Resource Manager takes as a stack,
# with your SSH public key inside it as `authorized_keys`.
#
#   powershell -File deploy/oracle/build-stack.ps1 [-PublicKey ~/.ssh/hasalon_oracle.pub]
#
# Output: deploy/oracle/dist/hasalon-oracle-stack.zip (gitignored).
param(
  [string]$PublicKey = (Join-Path $HOME '.ssh/hasalon_oracle.pub')
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $PublicKey)) {
  throw "No public key at $PublicKey. Make one with: ssh-keygen -t ed25519 -N '""' -f $HOME/.ssh/hasalon_oracle"
}

$here = $PSScriptRoot
$stage = Join-Path ([IO.Path]::GetTempPath()) ("hasalon-stack-" + [guid]::NewGuid())
New-Item -ItemType Directory $stage | Out-Null
try {
  foreach ($f in 'main.tf', 'cloud-init.yaml', 'bootstrap.sh', 'hasalon-deploy.sh', 'Caddyfile') {
    # LF only: these run on Linux. main.tf strips CRs too; this is belt and braces.
    $text = [IO.File]::ReadAllText((Join-Path $here $f)) -replace "`r", ''
    [IO.File]::WriteAllText((Join-Path $stage $f), $text, (New-Object Text.UTF8Encoding $false))
  }
  $key = ([IO.File]::ReadAllText((Resolve-Path $PublicKey)) -replace "`r", '').Trim()
  [IO.File]::WriteAllText((Join-Path $stage 'authorized_keys'), "$key`n", (New-Object Text.UTF8Encoding $false))

  $dist = Join-Path $here 'dist'
  New-Item -ItemType Directory -Force $dist | Out-Null
  $zip = Join-Path $dist 'hasalon-oracle-stack.zip'
  Remove-Item $zip -ErrorAction SilentlyContinue
  Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip
  Write-Host "Wrote $zip"
} finally {
  Remove-Item -Recurse -Force $stage
}
