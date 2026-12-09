# Image for the Windows app's Jenkins stages: the .NET 8 SDK, which cross-compiles the WPF app for
# Windows on Linux, plus NSIS for the installer and zip for the portable download.
ARG DOTNET_IMAGE=mcr.microsoft.com/dotnet/sdk:8.0-bookworm-slim
FROM ${DOTNET_IMAGE}

RUN apt-get update \
  && apt-get install -y --no-install-recommends nsis zip jq \
  && rm -rf /var/lib/apt/lists/* \
  # Jenkins runs the container as its own user, uid 1000. .NET looks up the current user for named
  # mutexes (the SDK takes one on first run), and fails when /etc/passwd doesn't know the uid.
  && useradd --uid 1000 --user-group --create-home --shell /bin/sh jenkins
