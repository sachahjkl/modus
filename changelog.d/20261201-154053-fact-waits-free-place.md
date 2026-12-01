type: Fixed

**A fact wait that only a failure template renders is refused.** `modustool fact_waits` accepted any wait whose prefix also has a fact of a failure, as `block: {failure}`, so a wait with one wrong byte passed the check and ran its machine to the hang bound. Such a wait is now refused with its place and the nearest other template; a `fails_on` text that names a failure stays accepted.
