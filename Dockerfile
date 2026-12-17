# StratusGeo ISSM image
#
# 2i2c's "inherit from a community image" pattern: start FROM the published
# StratusGeo Python image (so every package is identical) and add only:
#   - gcc/g++/gfortran, autotools, cmake
#   - ISSM compiled from source with its Python interface, against the
#     StratusGeo Python, following the ISSM Linux install docs
#
# Upgrade by changing the pinned values below in a pull request.

# The StratusGeo Python image live on the hub (find it with
# `echo $JUPYTER_IMAGE_SPEC` in a StratusGeo terminal)
FROM quay.io/cryointhecloud/cryo-hub-image:REPLACE_WITH_LIVE_TAG

# An ISSM commit SHA (preferred, for reproducible builds) or a branch name
ARG ISSM_REF=main
# External package script names from the ISSM Linux install docs
ARG PETSC_SCRIPT=install-3.25-linux.sh
# The base image puts conda first on PATH. Compile with a system-only PATH so
# ISSM's external packages use Ubuntu's compilers, not conda's (see "A Note
# About Anaconda" in the ISSM install docs). Only Python comes from conda.
ARG BUILD_PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

SHELL ["/bin/bash", "-o", "pipefail", "-c"]
USER root
ENV DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------------------
# 1. Build tools (for ISSM, and for users)
# ---------------------------------------------------------------------------
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
        build-essential gfortran \
        autoconf automake libtool libtool-bin m4 pkg-config cmake \
        git curl wget ca-certificates unzip patch python3 libssl-dev zlib1g-dev \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

# Some systems need this so the linker finds libstdc++ (ISSM Linux docs)
RUN [ -e /usr/lib/x86_64-linux-gnu/libstdc++.so ] \
 || ln -s /usr/lib/x86_64-linux-gnu/libstdc++.so.6 /usr/lib/x86_64-linux-gnu/libstdc++.so

# ISSM lives in /opt, NOT $HOME: the hub mounts each user's volume over $HOME
ENV ISSM_DIR=/opt/issm
RUN mkdir -p "${ISSM_DIR}" && chown "${NB_USER}:${NB_USER}" "${ISSM_DIR}"

# ---------------------------------------------------------------------------
# 2. Python packages ISSM's Python interface needs (ISSM docs: matplotlib,
#    netcdf4, numpy, pyshp, scipy). The constraints file freezes everything
#    already in the StratusGeo environment, so only missing packages are
#    added and nothing existing can change; pip errors out on a conflict.
# ---------------------------------------------------------------------------
USER ${NB_USER}
RUN "${NB_PYTHON_PREFIX}/bin/python" -m pip list --format=freeze > /tmp/constraints.txt \
 && "${NB_PYTHON_PREFIX}/bin/python" -m pip install --no-cache-dir \
        -c /tmp/constraints.txt matplotlib netCDF4 numpy pyshp scipy \
 && rm -f /tmp/constraints.txt

# ---------------------------------------------------------------------------
# 3. ISSM source at the pinned ref
# ---------------------------------------------------------------------------
WORKDIR ${ISSM_DIR}
RUN git init -q . \
 && git remote add origin https://github.com/ISSMteam/ISSM.git \
 && git fetch -q --depth 1 origin "${ISSM_REF}" \
 && git checkout -q FETCH_HEAD \
 && git rev-parse HEAD | tee "${ISSM_DIR}/BUILD_COMMIT"

# ---------------------------------------------------------------------------
# 4. External packages, in the order given by the ISSM Linux docs.
#    environment.sh is sourced at the start of each step so each package
#    finds the ones installed before it. One step per package, so a failed
#    build resumes where it stopped.
# ---------------------------------------------------------------------------
WORKDIR ${ISSM_DIR}/externalpackages
RUN export PATH="${BUILD_PATH}"; source "${ISSM_DIR}/etc/environment.sh"; set -e; \
    cd autotools && ./install-linux.sh
RUN export PATH="${BUILD_PATH}"; source "${ISSM_DIR}/etc/environment.sh"; set -e; \
    cd cmake && ./install.sh
# PETSc also builds MPICH, METIS, ParMETIS, MUMPS, ScaLAPACK and BLAS/LAPACK:
# the slowest step. HWLOC_COMPONENTS=stop avoids a known MPI test timeout.
RUN export PATH="${BUILD_PATH}"; source "${ISSM_DIR}/etc/environment.sh"; set -e; \
    export HWLOC_COMPONENTS=stop; \
    cd petsc && ls install-*linux*.sh && ./"${PETSC_SCRIPT}"
RUN export PATH="${BUILD_PATH}"; source "${ISSM_DIR}/etc/environment.sh"; set -e; \
    cd triangle && ./install-linux.sh

# ---------------------------------------------------------------------------
# 5. Configure and compile ISSM: the Python configure line from the ISSM
#    Linux docs, pointed at the StratusGeo Python. LDFLAGS adds rpaths so
#    ISSM's modules and issm.exe find their libraries without users having
#    to source environment.sh.
# ---------------------------------------------------------------------------
WORKDIR ${ISSM_DIR}
RUN export PATH="${BUILD_PATH}"; source "${ISSM_DIR}/etc/environment.sh"; set -e; \
    PETSC="${ISSM_DIR}/externalpackages/petsc/install"; \
    TRIANGLE="${ISSM_DIR}/externalpackages/triangle/install"; \
    export LDFLAGS="-Wl,-rpath,${PETSC}/lib -Wl,-rpath,${TRIANGLE}/lib -Wl,-rpath,${ISSM_DIR}/lib"; \
    autoreconf -ivf; \
    ./configure \
        --prefix="${ISSM_DIR}" \
        --with-python="${NB_PYTHON_PREFIX}/bin/python" \
        --with-mpi-include="${PETSC}/include" \
        --with-mpi-libflags="-L${PETSC}/lib -lmpi -lmpicxx -lmpifort" \
        --with-fortran-lib="-L/usr/lib/x86_64-linux-gnu -lgfortran" \
        --with-metis-dir="${PETSC}" \
        --with-parmetis-dir="${PETSC}" \
        --with-blas-lapack-dir="${PETSC}" \
        --with-scalapack-dir="${PETSC}" \
        --with-mumps-dir="${PETSC}" \
        --with-petsc-dir="${PETSC}" \
        --with-triangle-dir="${TRIANGLE}"; \
    make -j"$(nproc)"; \
    make install; \
    make clean

# ---------------------------------------------------------------------------
# 6. Make ISSM importable in every notebook and terminal. A .pth file
#    APPENDS bin/ and lib/ to Python's path (the ISSM docs' sys.path.append),
#    so ISSM's many modules can never shadow packages already installed.
# ---------------------------------------------------------------------------
RUN SITE="$("${NB_PYTHON_PREFIX}/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')" \
 && printf '%s\n' "${ISSM_DIR}/bin" "${ISSM_DIR}/lib" > "${SITE}/issm.pth"
# Appended so ISSM's tools (including PETSc's mpiexec) never shadow others
ENV PATH=${PATH}:${ISSM_DIR}/bin:${ISSM_DIR}/externalpackages/petsc/install/bin

# Back to the base image's working directory, then add the tests that
# repo2docker-action runs after every build (as in the 2i2c template)
WORKDIR ${REPO_DIR}
COPY image-tests image-tests
