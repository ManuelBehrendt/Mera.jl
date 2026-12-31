
# Introduction

!!! tip "Run it yourself"
    This page is also an executable **Jupyter notebook**: [open / download `paraview_intro.ipynb`](https://github.com/ManuelBehrendt/Notebooks/blob/master/Mera-Docs/version_1.1/paraview/paraview_intro.ipynb). The notebooks run end-to-end and double as part of Mera's test suite.

This section guides the export of simulation data in the VTK (Visualization Toolkit) format, a widely recognized standard for 3D visualization in scientific computing. The exported files are compatible with visualization tools like ParaView (an open-source software), allowing for detailed analysis and rendering of complex datasets. Both the exported hydro cells and particle data can be opened together in ParaView. The export of gas cells uses all threads of Julia for a part of its work, the corners of the cells. Start Julia or your Jupyter Notebook with several threads for this. The files are the same with any number of threads. ParaView can also run on a server with MPI.

You can download the necessary files here: https://www.paraview.org.

```julia
using Mera
```

```julia
?export_vtk
```


Online with figures and output: https://manuelbehrendt.github.io/Mera.jl/stable/paraview/paraview_intro
