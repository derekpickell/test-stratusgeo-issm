# StratusGeo ISSM image

The StratusGeo Python image with **the same packages, plus ISSM** (compiled
from source, Python interface) **and autotools, CMake, gcc/gfortran**.
MATLAB is not included for now.

Built with 2i2c's ["inherit from a community image" pattern](https://github.com/yuvipanda/example-inherit-from-community-image):
a short `Dockerfile` starts `FROM` the published StratusGeo image and adds only
what is new. `jupyterhub/repo2docker-action` builds it, runs the tests in
`image-tests/`, and pushes it to Docker Hub.

| File | Purpose |
|---|---|
| `Dockerfile` | `FROM` the StratusGeo image; adds build tools and ISSM. Pinned versions at the top |
| `image-tests/test_image.py` | Run after every build: tools, libraries, MPI, and ISSM used from Python (`issmversion`, meshing a square) |
| `.github/workflows/test.yaml` | Pull requests: build and test, never push |
| `.github/workflows/build.yaml` | Merges to `main`: build, test, push to Docker Hub |

Why compile ISSM instead of using the precompiled Python version: that one is
built for Python 3.11, and compiled Python modules only load in the Python
version they were built for. Compiling against the StratusGeo Python makes ISSM
importable in every StratusGeo notebook, with no separate environment.

How ISSM is set up for users: `ISSM_DIR=/opt/issm`, and a `issm.pth` file adds
ISSM's `bin/` and `lib/` to the *end* of Python's path, so in any notebook:

```python
from issmversion import issmversion
issmversion()
```

---

## One-time setup

1. **Docker Hub**: create a **public** repository, e.g. `stratusgeo-issm`, under
   the account or organization that will own it. Then create an access token
   (Account settings → Personal access tokens) with **Read & Write** permission.
2. **GitHub**: create a **public** repository (public repos get GitHub Actions
   for free), and upload these files, including the hidden `.github` folder
   (Cmd + Shift + . shows it on a Mac).
3. **GitHub secrets**: in the repository, Settings → Secrets and variables →
   Actions, add `DOCKERHUB_USERNAME` (the Docker Hub user that created the
   token) and `DOCKERHUB_TOKEN` (the token).
4. **Image name**: in both `.github/workflows/*.yaml` files, replace
   `YOUR_DOCKERHUB_NAME/stratusgeo-issm` with your repository's name.

## Pin the versions (top of `Dockerfile`)

- `FROM`: replace `REPLACE_WITH_LIVE_TAG` with the StratusGeo Python image's
  tag. In a StratusGeo terminal, `echo $JUPYTER_IMAGE_SPEC` prints it.
- `ISSM_REF`: a full ISSM commit SHA (with green checks) from
  https://github.com/ISSMteam/ISSM/commits/main. `main` works for a first try,
  but then every rebuild may get a different ISSM.
- `PETSC_SCRIPT`: leave as is unless that ISSM version ships a different one
  (the build log lists the available scripts).

Tip: if you have the configure line and external packages from the ISSM build
that already works on the StratusGeo Python image, compare them with steps 4
and 5 of the `Dockerfile`, and prefer them where they differ.

## Build and test

1. **Open a pull request** with the pinned versions. `test.yaml` builds the
   image (expect 1.5 to 4 hours, mostly PETSc) and runs `image-tests/`. Watch it
   under the **Actions** tab. Green check = it built and ISSM works from the
   StratusGeo Python. Red X = open the log; the failing test's name says what
   is wrong (see Troubleshooting).
2. **Merge** to `main`. `build.yaml` builds, tests and pushes. The log shows
   the pushed tag, a 12-character commit hash such as `55adca9b2caa`.
3. **Test on the hub**: a StratusGeo admin starts a server with the **Other**
   image option set to `YOUR_DOCKERHUB_NAME/stratusgeo-issm:<tag>`. In a
   notebook, run `issmversion()` as above and one ISSM Python tutorial. Also
   check the Linux Desktop and home directory work as usual.

Optional, building on your own computer instead (Intel/AMD, Docker, ~60 GB
free disk): `docker build -t issm-test .`, then
`docker run --rm issm-test python -m pytest -v image-tests`.

## Deploy

The admin emails 2i2c support with the full image name and tag, asking them
to add "ISSM" to StratusGeo's image options. Before each workshop, tell 2i2c
the date and number of attendees. **Rollback** = ask for the previous tag.

## Updating

Every change is a pull request that edits a pinned value: a new StratusGeo
Python image (`FROM` tag) or a new ISSM version (`ISSM_REF`). Each rebuild
compiles ISSM from scratch, so it takes the full build time.

## Troubleshooting

Most of these come from the ISSM troubleshooting docs.

| Failing test or symptom | Fix |
|---|---|
| pip error in step 2 | A package ISSM needs conflicts with the StratusGeo environment; ask the StratusGeo team to add it to their image |
| PETSc: `Timeout: Unable to run MPI program` | `HWLOC_COMPONENTS=stop` is already set for the build; if `test_mpi_runs` also fails, add `ENV HWLOC_COMPONENTS=stop` |
| PETSc: `Error running configure on MPICH` | Add `--FFLAGS="-fallow-argument-mismatch"` to the PETSc script's options |
| ISSM configure can't find Python, NumPy or its headers | Check the `--with-python` path, and `config.log` in `/opt/issm` |
| `test_issm_python_module_libraries` (e.g. `libpython` not found) | Add `-Wl,-rpath,${NB_PYTHON_PREFIX}/lib` to `LDFLAGS` in step 5 |
| `test_mesh_square_with_triangle` imports the wrong `triangle` | A different package named `triangle` is installed in the environment and takes precedence; ask on ISSM's GitHub Discussions, or put ISSM first in `issm.pth` order (riskier) |
| Crashes or odd errors when importing ISSM | A library clash between conda's and ISSM's copies (often MPI or libgfortran); see ISSM docs, Troubleshooting, and "A Note About Anaconda" |
| CI hits the 6-hour limit or runs out of disk | Build once on a bigger machine and compare times, or ask 2i2c for advice |

ISSM help: https://github.com/ISSMteam/ISSM/discussions. ISSM's own CI
configurations are in the `jenkins/` folder of the ISSM repository.
