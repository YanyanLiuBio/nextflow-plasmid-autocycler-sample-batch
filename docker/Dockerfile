# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

# Autocycler environment (all assemblers used by bin/autocycler_full.sh)
FROM mambaorg/micromamba:1.5.5

ENV MAMBA_DOCKERFILE_ACTIVATE=1 \
    PATH=/opt/conda/envs/autocycler/bin:$PATH \
    HOME=/home/micromamba \
    PLASSEMBLER_DB=/opt/plassembler_db

WORKDIR /data

# The pipeline runs containers as the calling user (docker.runOptions = '-u $(id -u):$(id -g)'),
# so create writable directories up front.
USER root
RUN mkdir -p /data /tmp /.conda /home/micromamba /opt/plassembler_db && \
    chown -R 1000:1000 /data /tmp /.conda /home/micromamba /opt/plassembler_db
USER 1000

COPY autocycler.yml /tmp/environment.yml
RUN micromamba create -y -f /tmp/environment.yml && \
    micromamba clean --all --yes

# Plassembler needs its database; Autocycler helper finds it via $PLASSEMBLER_DB.
# Without it every Plassembler job fails (silently, because failed assembler jobs are tolerated).
RUN plassembler download -d /opt/plassembler_db && \
    chmod -R a+rX /opt/plassembler_db

SHELL ["bash", "-c"]
RUN echo "micromamba activate autocycler" >> "$HOME/.bashrc"
CMD ["bash"]
