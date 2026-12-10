# How to get Contoso.Observability

Community sample (MIT) that weaves **business-method spans** into .NET Framework and .NET 8 class libraries at build time. Not an Elastic-supported product — the adopting team owns maintenance.

Public repo: [github.com/ziftech/dotnetapm](https://github.com/ziftech/dotnetapm)

## Packages (Contoso.Observability v1.1.0)

| Package | Role |
|---|---|
| **Contoso.Observability** | Core weave + MSBuild props/targets — install on **class libraries** |
| **Contoso.Observability.Web** | IIS `ApmContextHttpModule` (labels / unhandled errors) — install on the **ASP.NET web app** only |
| Contoso.Observability.Log4Net | Optional — `%apm_trace_id` / `%apm_transaction_id` converters |
| Contoso.Observability.NLog | Optional — `${ContosoApmTraceId}` / `${ContosoApmTransactionId}` layout renderers |

Targets: `net462` (.NET Framework 4.6.2 through 4.8.1) and, for Contoso.Observability 1.1.0+, `net8.0` (.NET 8 and later; verified on .NET 8 and .NET 10). Older targets (.NET Framework 4.6.1 and lower, .NET 6/7) are not supported by the Elastic APM agent or its dependencies; 1.1.0 stops their build with `CONTOSO001`. Requires MSBuild 15+ (.NET 8: SDK 8+). Microsoft support: .NET Framework 4.6.2 ends January 12, 2027; .NET 8 and 9 ended November 10, 2026. Prefer .NET Framework 4.8 / 4.8.1 and .NET 10 ([compatibility matrix](compatibility-matrix.md)).

## Download prebuilt packages

Each release on [GitHub Releases](https://github.com/ziftech/dotnetapm/releases) attaches the four `.nupkg` files built and verified by `Pack-And-Verify.ps1`. The latest is [v1.1.0](https://github.com/ziftech/dotnetapm/releases/tag/v1.1.0). Copy them to a folder or push them to your internal feed, then install with `-Source <folder-or-feed>`.

## Build / pack locally

On a Windows machine with MSBuild and NuGet:

```powershell
git clone https://github.com/ziftech/dotnetapm.git
cd dotnetapm
./scripts/Pack-And-Verify.ps1 -Configuration Release
```

That builds the four projects, packs them into `./artifacts`, and verifies clean samples weave with **zero tracing source** in the sample projects.

Consume the local feed:

```powershell
# packages.config
nuget install Contoso.Observability -Version 1.1.0 -Source .\artifacts

# or PackageReference
dotnet add package Contoso.Observability --version 1.1.0 --source .\artifacts
```

Or publish the `.nupkg` files from `./artifacts` to your private NuGet feed and install from there (`-Source <your-feed>`).

## Install

**Class libraries (C# / VB)** — add `Contoso.Observability` only. Rebuild; public service methods become spans under the IIS (or worker) transaction. No method-by-method code changes.

**IIS / ASP.NET app** — also add `Contoso.Observability.Web` and register `ApmContextHttpModule`:
- **packages.config:** XDT in the package patches `Web.config` for you.
- **PackageReference:** XDT does not run — copy the module snippet from the package README into `Web.config`.

**Logging (optional):** add Log4Net or NLog companion if you want APM trace IDs in log lines.

## Minimal MSBuild props

Start narrow so you stay under Elastic APM’s ~500-span budget. Solution-level `Directory.Build.props`:

```xml
<Project>
  <PropertyGroup>
    <ContosoTraceEnabled>true</ContosoTraceEnabled>
    <ContosoTraceTypeFilter>.*Service$</ContosoTraceTypeFilter>
    <ContosoTraceVisibility>Public</ContosoTraceVisibility>
    <ContosoTraceStartTransactions>false</ContosoTraceStartTransactions>
  </PropertyGroup>
</Project>
```

Workers / Windows services that need a root transaction: set `ContosoTraceStartTransactions=true` **in that project only**.

## WCF + ASP.NET estate

Fits a VB.NET (or C#) WCF + ASP.NET UI layout (contract → service → business/Process → DAL) when the host agent already owns the root transaction:

| Layer | Install |
|---|---|
| Business / Process / service **class libraries** | `Contoso.Observability` only; rebuild |
| ASP.NET UI host | Agent + `Contoso.Observability.Web` (`Web.config` / XDT) |
| WCF host | Agent config in **`App.config`** (or the host’s config). Do **not** add `Contoso.Observability.Web` — that package is an IIS `IHttpModule` |

Keep `ContosoTraceStartTransactions=false` on woven libraries so aspects emit **child spans** under the WCF/HTTP transaction. Do not leave hand-written `StartTransaction` in Process methods — those create competing roots; remove them after the weave is live.

Suggested first filter (widen later):

```xml
<ContosoTraceTypeFilter>Service$|Process$</ContosoTraceTypeFilter>
```

Runtime kill switch / exclude keys go in the **same config the host process reads** (`Web.config` for UI, `App.config` for a WCF Windows Service / self-host).

Step-by-step for that layout: **[docs/wcf-aspnet-nuget-guide.md](wcf-aspnet-nuget-guide.md)**.

## Deeper config

Filters, runtime kill switch / exclude, request labels, agent version pins, and CI notes: see **[docs/nuget-quickstart.md](nuget-quickstart.md)**. Full pilot walkthrough: **[docs/customer-setup-guide.md](customer-setup-guide.md)**.
