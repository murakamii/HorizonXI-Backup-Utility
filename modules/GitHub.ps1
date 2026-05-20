Set-StrictMode -Version Latest

function ConvertTo-GitHubRef {
    <#
    Parse a GitHub URL into { Owner, Repo, Branch, Path, Kind } where Kind is
    'root', 'tree' (subdirectory), or 'blob' (single file).
    Returns $null for non-GitHub URLs.
    #>
    param([Parameter(Mandatory)] [string] $Url)

    $u = $Url.TrimEnd('/')
    if ($u -notmatch '^https?://github\.com/([^/]+)/([^/]+)(.*)$') {
        return $null
    }

    $owner = $matches[1]
    $repo  = $matches[2]
    $rest  = $matches[3]

    # repo root, no further path
    if ([string]::IsNullOrWhiteSpace($rest)) {
        return [PSCustomObject]@{
            Owner = $owner; Repo = $repo; Branch = $null; Path = $null; Kind = 'root'
        }
    }

    # /tree/<branch>/<path> or /blob/<branch>/<path>
    if ($rest -match '^/(tree|blob)/([^/]+)(/(.*))?$') {
        $kind = $matches[1]
        $branch = $matches[2]
        $path = $null
        if ($matches.Count -ge 5) { $path = $matches[4] }
        return [PSCustomObject]@{
            Owner = $owner; Repo = $repo; Branch = $branch; Path = $path; Kind = $kind
        }
    }

    # Some other suffix we don't understand - treat as root
    return [PSCustomObject]@{
        Owner = $owner; Repo = $repo; Branch = $null; Path = $null; Kind = 'root'
    }
}

function Invoke-GitHubApi {
    param(
        [Parameter(Mandatory)] [string] $Path,
        [hashtable] $Query,
        [string] $Token
    )

    $url = "https://api.github.com$Path"
    if ($Query -and $Query.Count -gt 0) {
        $pairs = $Query.GetEnumerator() | ForEach-Object {
            "{0}={1}" -f [uri]::EscapeDataString($_.Key), [uri]::EscapeDataString($_.Value)
        }
        $url = "${url}?" + ($pairs -join '&')
    }

    $headers = @{
        'Accept'     = 'application/vnd.github+json'
        'User-Agent' = 'horizonxi-tools'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
    if ($Token) { $headers['Authorization'] = "Bearer $Token" }

    try {
        $resp = Invoke-WebRequest -Uri $url -Headers $headers -UseBasicParsing -ErrorAction Stop
        $rateRemaining = $resp.Headers['X-RateLimit-Remaining']
        $body = $resp.Content | ConvertFrom-Json
        return [PSCustomObject]@{
            Ok = $true
            Data = $body
            RateRemaining = $rateRemaining
            Status = $resp.StatusCode
        }
    }
    catch {
        $errMsg = $_.Exception.Message
        $status = $null
        if ($_.Exception.Response) {
            try { $status = [int]$_.Exception.Response.StatusCode } catch {}
        }
        return [PSCustomObject]@{
            Ok = $false
            Error = $errMsg
            Status = $status
        }
    }
}

function Get-LatestGitHubCommit {
    <#
    Get the latest commit touching a GitHub repo or subpath.
    Returns { Sha, Message, Date, Url } or $null if unable.
    #>
    param(
        [Parameter(Mandatory)] $Ref,   # output of ConvertTo-GitHubRef
        [string] $Token
    )

    $query = @{ 'per_page' = '1' }
    if ($Ref.Branch) { $query['sha'] = $Ref.Branch }
    if ($Ref.Path)   { $query['path'] = $Ref.Path }

    $apiPath = "/repos/$($Ref.Owner)/$($Ref.Repo)/commits"
    $result = Invoke-GitHubApi -Path $apiPath -Query $query -Token $Token

    if (-not $result.Ok) {
        return [PSCustomObject]@{
            Ok = $false
            Error = $result.Error
            Status = $result.Status
            RateRemaining = $null
        }
    }

    if (-not $result.Data -or $result.Data.Count -eq 0) {
        return [PSCustomObject]@{
            Ok = $false
            Error = 'No commits returned'
            Status = $result.Status
            RateRemaining = $result.RateRemaining
        }
    }

    $first = $result.Data[0]
    return [PSCustomObject]@{
        Ok = $true
        Sha = $first.sha
        ShortSha = $first.sha.Substring(0, 7)
        Message = ($first.commit.message -split "`n")[0]
        Date = $first.commit.author.date
        Url = $first.html_url
        RateRemaining = $result.RateRemaining
    }
}
