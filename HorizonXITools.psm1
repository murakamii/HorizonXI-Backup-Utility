Set-StrictMode -Version Latest

. $PSScriptRoot\modules\Config.ps1
. $PSScriptRoot\modules\Addons.ps1
. $PSScriptRoot\modules\GitHub.ps1
. $PSScriptRoot\modules\Updates.ps1
. $PSScriptRoot\modules\Backup.ps1
. $PSScriptRoot\modules\Notify.ps1

Export-ModuleMember -Function @(
    'Get-HXConfig',
    'Get-HXAddonsRegistry',
    'Get-HXState',
    'Save-HXState',
    'Get-HXToolsRoot',
    'Get-HXIgnoreSet',
    'Get-HXCustomUrls',
    'Get-LoadedAddonsFromDefaultTxt',
    'Get-InstalledAddonFolders',
    'Resolve-AddonRegistryEntry',
    'Resolve-LoadedAddonFolders',
    'ConvertTo-GitHubRef',
    'Get-LatestGitHubCommit',
    'Invoke-HXCheckUpdates',
    'Invoke-HXBackup',
    'Get-HXBackupList',
    'Set-HXAddonUrl',
    'Remove-HXAddonUrl',
    'Send-HXToast',
    'Send-HXUpdateNotification'
)
