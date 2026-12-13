#!/usr/bin/env pwsh
# tools/check.ps1 - Lua static-analysis gate.
#
# Prefers luacheck (undefined globals + unused locals + syntax); falls back to a
# luaparser syntax-only check; prints install steps if neither is present. Run it
# before committing a non-trivial Lua change or before a /reload.
#
# The checker binaries are not committed. luacheck.exe and luasyntax.py are taken from
# this folder when present, otherwise from the sibling ..\JustAC\tools checkout.
#
# Usage:
#   tools/check.ps1                  # whole addon (per .luacheckrc)
#   tools/check.ps1 Core.lua ...     # specific files
#
# Exit: 0 clean, 1 warnings/errors found, 2 no checker available.

param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Files)
$ErrorActionPreference = 'Stop'
$tools = $PSScriptRoot
$root  = Split-Path -Parent $tools
$shared = Join-Path (Split-Path -Parent $root) 'JustAC\tools'
# @(...) forces an array so a single file isn't splatted character-by-character.
if ($Files) { $Files = @($Files | ForEach-Object { (Resolve-Path $_).Path }) }

function Find-Tool([string]$name) {
    foreach ($dir in @($tools, $shared)) {
        $path = Join-Path $dir $name
        if (Test-Path $path) { return $path }
    }
    return $null
}

# 1) luacheck: tools/luacheck.exe, ..\JustAC\tools\luacheck.exe, else one on PATH
$luacheck = Find-Tool 'luacheck.exe'
if (-not $luacheck) {
    $onPath = Get-Command luacheck -ErrorAction SilentlyContinue
    $luacheck = if ($onPath) { $onPath.Source } else { $null }
}
$luasyntax = Find-Tool 'luasyntax.py'
$py = Get-Command python -ErrorAction SilentlyContinue
$hasParser = $false
if ($py -and $luasyntax) { & $py.Source -c 'import luaparser' 2>$null; $hasParser = ($LASTEXITCODE -eq 0) }

function Get-LuaTargets {
    if ($Files) { return $Files }
    Get-ChildItem -Recurse -Filter *.lua -File |
        Where-Object { $_.FullName -notmatch '[\\/](Libs|dist|Tests|tools)[\\/]' } |
        ForEach-Object FullName
}

Push-Location $root
try {
    if ($luacheck) {
        $targets = @(if ($Files) { $Files } else { '.' })
        & $luacheck @targets
        $code = $LASTEXITCODE
    }
    elseif ($hasParser) {
        # 2) luaparser syntax-only fallback (Python)
        Write-Host 'luacheck.exe not found - luaparser syntax-only fallback (no undefined-global check).' -ForegroundColor Yellow
        $targets = @(Get-LuaTargets)
        & $py.Source $luasyntax @targets
        $code = $LASTEXITCODE
    }
    else {
        # 3) nothing available - tell the user what to install
        Write-Host 'No Lua checker found. Install one:' -ForegroundColor Red
        Write-Host '  luacheck (recommended - undefined globals + syntax):'
        Write-Host '    curl -L -o tools/luacheck.exe https://github.com/mpeterv/luacheck/releases/download/0.23.0/luacheck.exe'
        Write-Host '  luaparser (syntax-only fallback, needs Python and ..\JustAC\tools\luasyntax.py):'
        Write-Host '    python -m pip install luaparser'
        $code = 2
    }
    # Lua 5.1 compile limits (60 upvalues, 200 locals per function), which luacheck does
    # not know. Crossing either kills the whole file in game. WARN lines fail the check.
    if ($luacheck) {
        if ($hasParser) {
            $limitTargets = @(Get-LuaTargets)
            $limits = & $py.Source $luasyntax @limitTargets 2>&1
            $limitCode = $LASTEXITCODE
            $flagged = @($limits | Where-Object { $_ -match '^FAIL|WARN' })
            if ($limitCode -ne 0 -or $flagged.Count -gt 0) {
                Write-Host ''
                Write-Host 'Lua 5.1 compile limits:' -ForegroundColor Red
                $flagged | ForEach-Object { Write-Host $_ }
                if ($code -eq 0) { $code = 1 }
            }
        }
        else {
            Write-Host 'luaparser or luasyntax.py missing - Lua 5.1 compile limits not checked (python -m pip install luaparser lupa).' -ForegroundColor Yellow
        }
    }
}
finally { Pop-Location }
exit $code
