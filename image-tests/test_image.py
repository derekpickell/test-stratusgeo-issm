"""Image tests, run by repo2docker-action after every build.
Run them by hand inside the image with:

    python -m pytest -v image-tests
"""
import glob
import os
import shutil
import subprocess

import pytest

ISSM_DIR = os.environ.get("ISSM_DIR", "/opt/issm")

SQUARE_EXP = """## Name:square
## Icon:0
# Points Count  Value
5 1.000000
# X pos Y pos
0.0 0.0
100000.0 0.0
100000.0 100000.0
0.0 100000.0
0.0 0.0
"""


def missing_libraries(path):
    env = {k: v for k, v in os.environ.items() if k != "LD_LIBRARY_PATH"}
    result = subprocess.run(["ldd", path], env=env, capture_output=True, text=True)
    return [l.strip() for l in (result.stdout + result.stderr).splitlines() if "not found" in l]


def issm_compiled_modules():
    return sorted(glob.glob(f"{ISSM_DIR}/lib/*.so"))


# --- Build tools for users --------------------------------------------------

@pytest.mark.parametrize(
    "tool",
    ["gcc", "g++", "gfortran", "make", "autoconf", "automake",
     "libtoolize", "libtool", "cmake", "pkg-config", "git"],
)
def test_build_tool_on_path(tool):
    assert shutil.which(tool), f"{tool} is not on PATH"


# --- ISSM build ---------------------------------------------------------------

def test_issm_solver_present():
    assert os.access(f"{ISSM_DIR}/bin/issm.exe", os.X_OK)


def test_issm_solver_libraries():
    missing = missing_libraries(f"{ISSM_DIR}/bin/issm.exe")
    assert not missing, f"issm.exe is missing libraries: {missing}"


def test_issm_python_modules_built():
    assert issm_compiled_modules(), f"no compiled Python modules in {ISSM_DIR}/lib"


@pytest.mark.parametrize("module", issm_compiled_modules() or ["<none>"], ids=os.path.basename)
def test_issm_python_module_libraries(module):
    if module == "<none>":
        pytest.skip("no compiled modules found")
    missing = missing_libraries(module)
    assert not missing, f"{os.path.basename(module)}: {missing}"


def test_mpi_runs():
    mpiexec = f"{ISSM_DIR}/externalpackages/petsc/install/bin/mpiexec"
    assert os.access(mpiexec, os.X_OK), "PETSc's mpiexec is missing"
    result = subprocess.run([mpiexec, "-n", "2", "true"], capture_output=True, timeout=60)
    assert result.returncode == 0, result.stderr.decode()


# --- ISSM from Python, in the StratusGeo environment ---------------------------

@pytest.mark.parametrize("package", ["numpy", "scipy", "matplotlib", "netCDF4", "shapefile"])
def test_issm_python_dependency_importable(package):
    __import__(package)


def test_issmversion():
    from issmversion import issmversion
    issmversion()


def test_mesh_square_with_triangle(tmp_path):
    from model import model
    from triangle import triangle
    exp = tmp_path / "square.exp"
    exp.write_text(SQUARE_EXP)
    md = triangle(model(), str(exp), 5000.)
    assert md.mesh.numberofvertices > 100
    assert md.mesh.numberofelements > 100
