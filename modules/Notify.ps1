Set-StrictMode -Version Latest

function Send-HXToast {
    <#
    Show a Windows toast notification using the WinRT ToastNotificationManager.
    Falls back silently if WinRT is unavailable.
    Returns $true on success, $false otherwise.
    #>
    param(
        [Parameter(Mandatory)] [string] $Title,
        [Parameter(Mandatory)] [string] $Body,
        [string] $AppId = 'horizonxi-tools'
    )

    try {
        # Load WinRT toast types (Windows 10+)
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.UI.Notifications.ToastNotification, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
    }
    catch {
        return $false
    }

    $xmlString = @"
<toast activationType="protocol" launch="">
  <visual>
    <binding template="ToastGeneric">
      <text>$([System.Security.SecurityElement]::Escape($Title))</text>
      <text>$([System.Security.SecurityElement]::Escape($Body))</text>
    </binding>
  </visual>
</toast>
"@

    try {
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml($xmlString)
        $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
        $notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId)
        $notifier.Show($toast)
        return $true
    }
    catch {
        return $false
    }
}

function Send-HXUpdateNotification {
    <#
    Given check-updates results, fire an OS notification if there are new commits.
    Silent no-op if there are no updates.
    #>
    param([Parameter(Mandatory)] $CheckResult)

    if ($CheckResult.UpdatesCount -le 0) { return }

    $updates = @($CheckResult.Results | Where-Object { $_.Status -eq 'new' })
    $names = $updates | Select-Object -ExpandProperty Addon -First 4
    $title = if ($CheckResult.UpdatesCount -eq 1) {
        "HorizonXI: 1 addon update available"
    } else {
        "HorizonXI: $($CheckResult.UpdatesCount) addon updates available"
    }
    $body = ($names -join ', ')
    if ($CheckResult.UpdatesCount -gt $names.Count) {
        $body += ", +$($CheckResult.UpdatesCount - $names.Count) more"
    }

    [void](Send-HXToast -Title $title -Body $body)
}
