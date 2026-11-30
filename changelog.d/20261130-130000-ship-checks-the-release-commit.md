type: Fixed

**Each release publishes its image again.** `modustool ship` builds the checks of the flake on the release commit before it makes the tag, and pushes nothing when a check fails. The release workflow then takes the machine test results from the binary cache, so a tag no longer ends as a release with no image, as from 0.106.0 to 0.116.0.
