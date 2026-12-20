param(
    [string]$Godot = 'godot_console',
    [string]$ReleaseTemplate = "$env:APPDATA/Godot/export_templates/4.7.2.stable/windows_release_x86_64.exe"
)
& (Join-Path $PSScriptRoot 'Test-GodotBuildGate.ps1') -Gate cinema @PSBoundParameters
