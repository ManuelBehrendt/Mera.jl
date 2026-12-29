# Notices of other projects

Mera.jl is under the MIT license, see [LICENSE](LICENSE). This file names the projects that parts of Mera's own code
follow. The packages that Julia installs together with Mera have licenses of their own.

## IndexedTables.jl and StructArrays.jl

`src/table.jl`, the module `Mera.IndexedTables`, is code of Mera. So that scripts and files from before version 1.14 keep
working, the names of its functions, types and stored fields, and some short methods, follow two packages:

- [IndexedTables.jl](https://github.com/JuliaData/IndexedTables.jl), Copyright (c) 2015 Julia Computing, Inc.
- [StructArrays.jl](https://github.com/JuliaArrays/StructArrays.jl), Copyright (c) 2018: Pietro Vertechi.

Neither of them is responsible for Mera's module. Both are under the MIT license:

> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## Test simulations

The test simulations are made with RAMSES. Their notices are in [testdata/NOTICE.md](testdata/NOTICE.md).
