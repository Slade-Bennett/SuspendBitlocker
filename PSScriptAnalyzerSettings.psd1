@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'                         # The output is for a person at the screen
        'PSAvoidGlobalVars'                             # The tests share state with their stand-ins
        'PSReviewUnusedParameter'                       # The stand-ins accept parameters they ignore
        'PSUseShouldProcessForStateChangingFunctions'   # Internal functions, not commands
        'PSShouldProcess'                               # -WhatIf is handled by the script itself
    )
}
