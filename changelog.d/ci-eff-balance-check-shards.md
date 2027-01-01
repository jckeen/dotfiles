### Changed

- Five of the slower test suites moved from CI's two long `checks` shards to the two
  short ones, so a pull request waits less for `checks`. Every suite still runs, and no
  check name changed.
