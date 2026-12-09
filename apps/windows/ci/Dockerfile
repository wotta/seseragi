# Image for the Windows app's Jenkins stages: the .NET 8 SDK, which cross-compiles the WPF app for
# Windows on Linux, plus NSIS for the installer and zip for the portable download.
ARG DOTNET_IMAGE=mcr.microsoft.com/dotnet/sdk:8.0-bookworm-slim
FROM ${DOTNET_IMAGE}

RUN apt-get update \
  && apt-get install -y --no-install-recommends nsis zip jq strace \
  && rm -rf /var/lib/apt/lists/* \
  # The base image runs dotnet once as root, which leaves /tmp/.dotnet (where .NET keeps named
  # mutexes) owned by root. Jenkins runs the container as its own user, who then can't create them.
  && rm -rf /tmp/.dotnet /tmp/NuGetScratch
