# Contoso Shipments — .NET APM lab (synthetic)

Public deck: **[Contoso .NET APM presentation](https://ziftech.github.io/dotnetapm/)** (`preso/`)

Adopting the NuGet package in your own apps (.NET Framework 4.6.2–4.8.1 and .NET 8+): **[Setup guide](docs/customer-setup-guide.md)** · [How to get the packages](docs/nuget-how-to-get.md) · [WCF + ASP.NET guide](docs/wcf-aspnet-nuget-guide.md) · [APM config + log correlation](docs/apm-config-and-log-correlation.md) · [ASPX on IIS + .NET 8 agent config](docs/aspx-and-net8-apm-config.md) · [Quickstart reference](docs/nuget-quickstart.md) · [Compatibility matrix](docs/compatibility-matrix.md)

.NET Framework 4.8 estate with old-style `.csproj` + `packages.config`:

| Project | Role |
|---|---|
| `Contoso.Shipments.Business` | Custom DLL (pricing CPU, WAITFOR DELAY, deep call chain, swallowed exception) |
| `ShipmentsWeb` | ASP.NET MVC 5 + log4net; calls TrackingApi via HttpClient and HttpWebRequest |
| `TrackingApi` | ASP.NET Web API 2 + NLog; 4xx + occasional 500 |
| `ShipmentsWorker` | Console timer — non-HTTP entry point |

## IIS layout

- Site `Shipments` on port 80
- Applications `/web` and `/tracking`
- Shared pool `SharedPool`

## Build on the VM

```powershell
cd C:\lab\src
powershell -ExecutionPolicy Bypass -File .\scripts\Build-And-Deploy.ps1
```

Secrets stay in Mac `~/dev/dotnetapm/.env` only — never in this tree. Optional lab overrides in `.env`: `VM_NAME`, `LAB_BUCKET`, `LAB_HOST_KUERY`, `LAB_ALERT_TAG`.
