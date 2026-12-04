## R CMD check results

0 errors | 0 warnings | 1 note

* This is a new submission.

## Notes for the reviewer

* The package is a client for a public web service of the Official Gazette of
  the State of Pernambuco, Brazil. The service is in Portuguese, so function
  names, documentation and messages are in Portuguese (`Language: pt-BR`).
* The service limits the number of requests per time window, so examples that
  reach the network are wrapped in `@examplesIf interactive()`, and vignette
  chunks that reach the network are not evaluated. Tests use mocked responses
  and never reach the network.
* The package caches past editions under `tools::R_user_dir("doepe", "cache")`.
  Nothing is written there until the user calls a function that downloads an
  edition; `doe_cache_limpar()` removes the files and
  `options(doepe.cache = FALSE)` disables the cache.
