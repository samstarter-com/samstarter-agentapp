## Overview

> **Obsolete for new deployments.** This .NET Framework agent is retained for existing installations only. Use the separate SamStarter Agent project for new installations after verifying its documented feature gaps meet your requirements.

This is a code base of agent https://samstarter.com

## Local Development

The service uses the endpoint in `App.config` by default. To point a development run at the local Agent API, set `SAMSTARTER_AGENT_API_BASE_ADDRESS` to `http://localhost:8081/agent/api` before the service starts. For an installed Windows service (which runs as LocalSystem), set that override as a machine-level environment variable and restart the service; setting it requires administrator privileges. The MSI build script sets the WiX company-check endpoint from its `BaseAddress` parameter.

The agent collects local device inventory and sends it to the configured endpoint. Do not start it against a real machine unless you intend to upload that machine's inventory. Release installer builds continue to check the production API.

## Build the MSI

Run the PowerShell build script from this folder, passing the Agent API base URL (not the `/companies/check` endpoint):

```powershell
.\build-msi.ps1 -BaseAddress "http://localhost:8081/agent/api"
```

The script restores legacy `packages.config` dependencies, builds the Windows service and custom actions, writes the supplied base address into the generated service config, and creates `artifacts\SamStarterAgent.msi`. The MSI's company check uses the matching `/companies/check` endpoint. Use `-OutputPath` to choose another MSI location and `-Force` to replace an existing output.

Required build tools: Visual Studio MSBuild, .NET Framework 4.0 and 4.5 targeting packs, and WiX Toolset v3.14 MSBuild targets. The script checks for these before building. It does not install the MSI or start the data-collecting service.