type: Removed

**The bootstrap check that could not fail.** `modustool self-host --verify-chains` is gone: it hashed the names of the stages and a catalog of recipes made of labels, so it passed whatever the stages built. The guest recipes of the old chain and its own `hex0` and `catm` are gone too. The reference runs of stage0-posix, GNU Mes and TinyCC on the host stay, with the hashes of their real outputs.
