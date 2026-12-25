# Getting help with Mera.jl

## Where to look first

- **The documentation**: <https://manuelbehrendt.github.io/Mera.jl/stable/>. The tutorials show
  each task on real simulations, and every page has a search box.
- **The docstrings**: type `?projection` (or any other function) in the Julia REPL.
- **The chat**: the button at the bottom right of every documentation page answers questions
  from the documentation.

## Where to ask

| you want to | go to |
|---|---|
| ask how to do something, or show what you made | [Discussions](https://github.com/ManuelBehrendt/Mera.jl/discussions) |
| report a bug or ask for a feature | [Issues](https://github.com/ManuelBehrendt/Mera.jl/issues), please search first |
| report a security problem | privately, as described in [SECURITY.md](SECURITY.md) |
| discuss a larger extension for your research | [mera@manuelbehrendt.com](mailto:mera@manuelbehrendt.com) |

## What helps in a bug report

- The output of `mera_install()` and `versioninfo()`, which name the Mera and Julia versions.
- The simulation code and version (for RAMSES, the `info_*.txt` of the output is enough).
- The smallest piece of code that shows the problem, and the full error message.
- If you can, the result you expected.

## What to expect

Mera.jl is maintained by one person alongside research, so answers are best effort, usually
within a few weeks. Support covers the latest 1.x release on Julia 1.10 and newer. The
`multicode` branch, which reads other simulation codes, is experimental and supported as time
allows.
