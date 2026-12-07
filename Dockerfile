# Copyright 2025 Terradue
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Stage 1: Build stage
FROM rockylinux/rockylinux:10.3-minimal AS builder

# Install necessary build tools
RUN microdnf -y update && \
    microdnf -y install curl tar python3 python3-pip python3-setuptools gcc wget && \
    microdnf clean all


# install yq
RUN VERSION="v4.45.4"                                                                               && \
    BINARY="yq_linux_amd64"                                                                         && \
    wget --quiet https://github.com/mikefarah/yq/releases/download/${VERSION}/${BINARY}.tar.gz -O - |\
    tar xz && mv ${BINARY} /usr/bin/yq   

#install oras
ARG ORAS_VERSION=1.3.0
RUN curl -LO "https://github.com/oras-project/oras/releases/download/v${ORAS_VERSION}/oras_${ORAS_VERSION}_linux_amd64.tar.gz" && \
    tar -xzf "oras_${ORAS_VERSION}_linux_amd64.tar.gz" && \
    mv oras /usr/local/bin/ && \
    chmod +x /usr/local/bin/oras && \
    oras version 

# Install runtime dependencies
RUN microdnf install -y --nodocs nodejs && \
    microdnf clean all && \
    curl -L https://github.com/jqlang/jq/releases/download/jq-1.8.1/jq-linux-amd64 -o /usr/bin/jq && \
    chmod +x /usr/bin/jq

WORKDIR /src
COPY . /src

# Build the plugin wheel using the backend declared in pyproject.toml.
RUN python3 -m pip wheel --no-cache-dir --no-deps --wheel-dir /src/dist .


# Stage 2: Final stage
FROM rockylinux/rockylinux:10.3-minimal AS runtime


RUN microdnf -y update && \
    microdnf -y install python3 python3-pip nodejs git jq && \
    microdnf clean all

# Set up a default user and home directory
ENV HOME=/home/neo

# Create a user with UID 1001, group root, and a home directory
RUN useradd -u 1001 -r -g 0 -m -d ${HOME} -s /sbin/nologin \
        -c "Default neo User" neo && \
    mkdir -p /app && \
    mkdir -p /prod && \
    chown -R 1001:0 /app && \
    chmod g+rwx ${HOME} /app

# Copy runtime tools from the build stage
COPY --from=builder /usr/bin/yq /usr/bin/yq
COPY --from=builder /usr/local/bin/oras /usr/bin/oras

# Switch to the non-root user
USER neo

# Copy the application files into the /app directory
COPY --chown=1001:0 . /app
WORKDIR /app

USER neo
WORKDIR /app

# Create a shared venv for the runtime and plugin
ENV VIRTUAL_ENV=/app/venv
ENV PATH="${VIRTUAL_ENV}/bin:${PATH}:/usr/bin"
RUN python3 -m venv /app/venv && \
    /app/venv/bin/pip install --no-cache-dir --upgrade pip


COPY --from=builder /src/dist/*.whl /app/dist/

# Install the host runtime alongside the plugin and verify plugin discovery.
RUN /app/venv/bin/pip install --no-cache-dir \
        "transpiler-mate-runtime>=1.4.0" /app/dist/*.whl && \
    transpiler-mate cwlwrap --help


WORKDIR /app

