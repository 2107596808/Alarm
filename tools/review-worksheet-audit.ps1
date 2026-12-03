param(
  [Parameter(Mandatory)] [string]$Directory
)

$ErrorActionPreference = 'Stop'
$audit = (Resolve-Path -LiteralPath $Directory).Path
$key = $env:TYPESAFE_API_KEY
if (-not $key) { throw 'Set TYPESAFE_API_KEY in the environment before running Jev.' }
$requests = @(Get-Content -LiteralPath (Join-Path $audit 'requests.jsonl') -Encoding UTF8 |
  ForEach-Object { ConvertFrom-Json -InputObject $_ -AsHashtable })
$results = @(foreach ($request in $requests) {
  $result = [ordered]@{id = $request.id; expectedEvidence = $request.expectedEvidence}
  for ($attempt = 0; $attempt -lt 3; $attempt++) {
    try {
      $params = @{
        Uri = 'https://api.typesafe.ai/v1/systemone'
        Method = 'Post'
        MaximumRedirection = 0
        Headers = @{Authorization = "Bearer $key"}
        ContentType = 'application/json; charset=utf-8'
        Body = ConvertTo-Json -InputObject $request.payload -Depth 12 -Compress
        TimeoutSec = 30
      }
      $decision = Invoke-RestMethod @params
      if (@($request.payload.questions.Keys | Where-Object {
        $decision.answers.$_.type -ne $request.payload.questions[$_].type
      }).Count) {
        $result.error = 'invalid-response'
      } else {
        $result.model = $decision.model
        $result.answers = $decision.answers
        $result.usage = $decision.usage
        $needs = $decision.answers.needsMaterial.noul
        $readable = $decision.answers.readableEvidence.noul
        $result.evidence = if ($needs -le 0.3) { 'self-contained' }
          elseif ($needs -lt 0.7) { 'uncertain-reference' }
          elseif ($readable -ge 0.7) { 'shared-text-supported' }
          elseif ($readable -le 0.3) { 'shared-text-missing' }
          else { 'uncertain-shared-text' }
        if ($request.payload.questions.Contains('anyCandidate')) {
          $candidate = $decision.answers.anyCandidate.noul
          $result.candidate = if ($candidate -ge 0.7) { $decision.answers.bestCandidate.choice }
            elseif ($candidate -le 0.3) { 'none' }
            else { 'uncertain' }
          if ($request.expectedEvidence) { $result.candidateMatchesFixture = $result.candidate -ceq $request.expectedEvidence }
        }
      }
      break
    } catch {
      $status = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { 0 }
      if ($attempt -eq 2 -or ($status -gt 0 -and $status -lt 500 -and $status -ne 429)) {
        $result.error = if ($status) { "HTTP $status" } else { $_.Exception.GetType().Name }
        break
      }
      Start-Sleep -Seconds ($attempt + 1)
    }
  }
  $result
  if ($result.error -in 'HTTP 401', 'HTTP 403', 'HTTP 451') { break }
})
$results | ForEach-Object { $_ | ConvertTo-Json -Depth 12 -Compress } |
  Set-Content -LiteralPath (Join-Path $audit 'decisions.jsonl') -Encoding UTF8
$success = @($results | Where-Object { $_.model }).Count
Write-Output "Jev: $success/$($requests.Count) successful"
if ($success -ne $requests.Count) { exit 1 }
