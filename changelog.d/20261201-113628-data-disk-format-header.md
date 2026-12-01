type: Changed

**A data disk names its format version.** The root block of a data disk starts with the magic `MODSTORE` and the version 8. A disk of another version is refused at mount with a fact that names both versions, and the tool prepares a new disk in place of a test disk of another version. A store table page holds 250 entries in place of 251.
