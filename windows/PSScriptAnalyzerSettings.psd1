# PSScriptAnalyzer settings for windows/*.ps1 (used by CI).
#
# PSAvoidUsingWriteHost is excluded on purpose: these are interactive console
# scripts whose output is coloured status lines for a person, not pipeline
# data. Write-Output would mix status text into anything the caller captures.
# Every other default rule at Error and Warning severity stays on.
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @('PSAvoidUsingWriteHost')
}
