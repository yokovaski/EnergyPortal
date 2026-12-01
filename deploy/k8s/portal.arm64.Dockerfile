# syntax=docker/dockerfile:1.7
#
# arm64 build of the portal for the Turing Pi test cluster (see deploy/k8s/README.md).
# Production does not use this file: it pulls the amd64 images built from EnergyPortal/Dockerfile.
#
# Everything that runs code runs on the build machine ($BUILDPLATFORM): the Vite build is plain JS and
# `dotnet publish -r linux-arm64` cross-compiles, ReadyToRun included. The arm64 stage only COPYs, so
# no emulation is needed. The Vite build stays in the SDK stage because vite.config.ts calls
# `dotnet dev-certs` before it builds. The csproj asks for a single-file publish; that needs an apphost,
# so it is turned off here and the image runs `dotnet EnergyPortal.dll` instead.

# Node is copied from the official image instead of installed through apt and the nodesource script,
# which made the build depend on two package mirrors (and once failed on them).
FROM --platform=$BUILDPLATFORM node:22-bookworm-slim AS node

FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:10.0 AS publish
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && node --version && npm --version

WORKDIR /src
COPY EnergyPortal/EnergyPortal.csproj EnergyPortal/
COPY DatabaseInterface/DatabaseInterface.csproj DatabaseInterface/
RUN dotnet restore EnergyPortal/EnergyPortal.csproj -r linux-arm64 /p:PublishReadyToRun=true

COPY EnergyPortal/package.json EnergyPortal/package-lock.json EnergyPortal/
RUN cd EnergyPortal && npm ci

COPY EnergyPortal/ EnergyPortal/
COPY DatabaseInterface/ DatabaseInterface/
# Writes the Vite build into EnergyPortal/wwwroot, which the publish below picks up.
RUN cd EnergyPortal && npm run build
RUN dotnet publish EnergyPortal/EnergyPortal.csproj -c Release -r linux-arm64 --self-contained false --no-restore \
    -o /app/publish /p:UseAppHost=false /p:PublishSingleFile=false /p:PublishReadyToRun=true \
 && mkdir /dpkeys

FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS runtime
# Data protection keys (Startup.cs). In the cluster a volume is mounted here; 1654 is $APP_UID of the
# .NET images, written as a number because this stage must not RUN anything (it is arm64).
COPY --from=publish --chown=1654:1654 /dpkeys /var/dpkeys
WORKDIR /app
COPY --from=publish /app/publish ./
USER $APP_UID
EXPOSE 8080
ENTRYPOINT ["dotnet", "EnergyPortal.dll"]
