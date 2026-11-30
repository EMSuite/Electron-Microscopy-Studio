import numpy as np, matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from orix import io, plot
from orix.vector import Miller
xmap = io.load("/home/user/Electron-Microscopy-Studio/DemoData/sdss_ferrite_austenite.ang")
print(xmap.phases)
ph = [p for i,p in xmap.phases if "erri" in p.name.lower()][0]
o = xmap[ph.name].orientations
print(ph.name, o.size)
fig = plt.figure(figsize=(12,4))
for k,hkl in enumerate([(1,0,0),(1,1,0),(1,1,1)]):
    m = Miller(hkl=hkl, phase=ph).symmetrise(unique=True)
    v = o.inv().outer(m).flatten() if False else (~o).outer(m).flatten()
    ax = fig.add_subplot(1,3,k+1, projection="stereographic")
    ax.pole_density_function(v, sigma=5, resolution=1)
    ax.set_title(str(hkl))
fig.savefig("/tmp/orix_pf.png", dpi=110)
from orix.measure import pole_density_function
for hkl in [(1,0,0),(1,1,0),(1,1,1)]:
    m = Miller(hkl=hkl, phase=ph).symmetrise(unique=True)
    v = (~o).outer(m).flatten()
    hist,(x,y) = pole_density_function(v, sigma=5, resolution=1)
    print(hkl, float(np.nanmax(hist)))
