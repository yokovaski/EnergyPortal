# syntax=docker/dockerfile:1.7
#
# arm64 build of the worker for the Turing Pi test cluster (see deploy/k8s/README.md).
# Production does not use this file: it pulls the amd64 images built from EnergyWorker/Dockerfile.
#
# The csproj asks for a single-file publish; that needs an apphost, so it is turned off here and the
# image runs `dotnet EnergyWorker.dll` instead.
#
# `dotnet publish -r linux-arm64` cross-compiles on the build machine ($BUILDPLATFORM); the arm64
# stage only COPYs, so no emulation is needed.

FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:10.0 AS publish
WORKDIR /src
COPY EnergyWorker/EnergyWorker.csproj EnergyWorker/
COPY DatabaseInterface/DatabaseInterface.csproj DatabaseInterface/
RUN dotnet restore EnergyWorker/EnergyWorker.csproj -r linux-arm64 /p:PublishReadyToRun=true
COPY EnergyWorker/ EnergyWorker/
COPY DatabaseInterface/ DatabaseInterface/
RUN dotnet publish EnergyWorker/EnergyWorker.csproj -c Release -r linux-arm64 --self-contained false --no-restore \
    -o /app/publish /p:UseAppHost=false /p:PublishSingleFile=false /p:PublishReadyToRun=true

FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS runtime
WORKDIR /app
COPY --from=publish /app/publish ./
USER $APP_UID
ENTRYPOINT ["dotnet", "EnergyWorker.dll"]
