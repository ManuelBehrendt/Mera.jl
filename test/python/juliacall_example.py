# The example of "Calling Mera from Python" (docs/src/switching_to_mera.md), run against this
# checkout on a public test simulation. The continuous integration runs it on every push
# (.github/workflows/fixtures.yml), so the page cannot drift from what works.
#
#     pip install juliacall
#     python test/python/juliacall_example.py <test data root>

import os
import sys

import juliapkg

root = os.path.abspath(sys.argv[1])
checkout = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

# the docs add the registered Mera; here it is this checkout. Either way juliapkg sets up the
# environment before Julia starts, so no package is replaced while it is loaded
juliapkg.add("Mera", "02f895e8-fdb1-4346-8fe6-c721699f5126", dev=True, path=checkout)

from juliacall import Main as jl
jl.seval("using Mera")

# the code of the docs page, on the Sedov blast instead of "/path/to/simulation"
path = jl.download_testdata("sedov3d_amr", dir=root, verbose=False)
info = jl.getinfo(7, path)
gas  = jl.gethydro(info)
mass = jl.msum(gas, jl.Symbol("g"))

rho = jl.getvar(gas, jl.Symbol("rho"), jl.Symbol("g_cm3")).to_numpy()

surface_density = jl.seval("g -> projection(g, :sd, :g_cm2; pxsize=[0.005, :cm]).maps[:sd]")
sd = surface_density(gas).to_numpy()

# the answers the docs promise: arrays in NumPy, and a map that holds the mass
assert rho.shape == (len(jl.getvar(gas, jl.Symbol("rho"))),)
assert sd.shape == (100, 100)
assert abs(sd.sum() * 0.005**2 / mass - 1) < 1e-12
print("Mera from Python: ok")
