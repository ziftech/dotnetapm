# WCF + ASP.NET — build Contoso.Observability and use it on your estate

Step-by-step for a typical .NET Framework estate with VB.NET (or C#) WCF services plus an ASP.NET UI: pack the community NuGet packages, install them on business libraries, keep the Elastic APM agent on the hosts, and verify named business spans in Kibana.

**Supportability:** Contoso.Observability is a community sample (MIT), not an Elastic-supported product. Your team owns maintenance, upgrades, and production risk.

**Target stack:** .NET Framework 4.6.2+ / 4.8, MSBuild 15+, class libraries, WCF (`App.config`), ASP.NET UI (`Web.config`). Public source: [github.com/ziftech/dotnetapm](https://github.com/ziftech/dotnetapm).

**PII caution:** Prefer low-cardinality labels (`country_code`, operation name, page-size bucket). Do **not** add raw PII (emails, mobiles, names) as APM labels. Keep `CaptureBody` off/restricted in production.

---

## 1. Pack the packages (public repo → private feed)

On a **Windows** machine with MSBuild and NuGet:

```powershell
git clone https://github.com/ziftech/dotnetapm.git
cd dotnetapm
./scripts/Pack-And-Verify.ps1 -Configuration Release
```

Output: four `.nupkg` files under `./artifacts` (verified against clean samples).

| Package | Where it goes |
|---|---|
| **Contoso.Observability** | Business / Process / Services **class libraries** |
| **Contoso.Observability.Web** | ASP.NET **UI** host only |
| Contoso.Observability.Log4Net / .NLog | Optional — trace IDs in log lines |

Publish the nupkgs from `./artifacts` to your **private NuGet feed**, then install with `-Source <your-feed>` (or temporarily use `.\artifacts`).

```powershell
# packages.config
nuget install Contoso.Observability -Version 1.0.2 -Source <your-feed>

# PackageReference
dotnet add package Contoso.Observability --version 1.0.2 --source <your-feed>
```

---

## 2. Install Contoso.Observability on business libraries

Add **Contoso.Observability** to the class libraries that contain WCF service implementations and Process/validation types. Do **not** weave every generated proxy or the DAL — Elastic APM already covers SQL/EF.

Place a solution-level `Directory.Build.props` next to the `.sln` so all woven libraries share the same filters:

```xml
<Project>
  <PropertyGroup>
    <ContosoTraceEnabled>true</ContosoTraceEnabled>
    <ContosoTraceTypeFilter>Service$|Process$</ContosoTraceTypeFilter>
    <ContosoTraceVisibility>Public</ContosoTraceVisibility>
    <ContosoTraceStartTransactions>false</ContosoTraceStartTransactions>
  </PropertyGroup>
</Project>
```

- `Service$|Process$` matches types like `IndividualService` and Process classes without hand-editing each project.
- **`ContosoTraceStartTransactions=false`** is required: aspects emit **child spans** under the existing WCF/HTTP transaction. Only set `true` on a worker that has **no** agent root of its own.
- Start narrow; Elastic APM caps ~**500 spans** per transaction. Widen filters later if needed.

No method-by-method APM code is required after a successful rebuild.

---

## 3. WCF host — agent in App.config (no Contoso.Observability.Web)

WCF services typically run under a host process that reads **`App.config`** (Windows Service or self-host). IIS-hosted WCF that shares an ASP.NET site still uses the site’s config for the agent; the `.Web` package is only for ASP.NET HTTP modules.

1. Ensure the Elastic APM .NET agent is configured for that process (profiler **or** host NuGet integration — not both profilers with EDOT on the same pool).
2. Set `ElasticApm:ServerUrl`, credential, `ServiceName`, and `Environment` in **`App.config`**.
3. **Do not** install `Contoso.Observability.Web` on a non-ASP.NET WCF host — that package is an IIS `IHttpModule` for ASP.NET only.

Expect auto: WCF operation as the **root transaction**, SQL/EF as spans. Contoso weave adds named business spans underneath.

---

## 4. UI host — agent + Contoso.Observability.Web

On the ASP.NET UI app:

1. Keep / add the Elastic APM agent with its own `ServiceName` (distinct from the WCF service).
2. Install **Contoso.Observability.Web** and register `ApmContextHttpModule`:
   - **packages.config:** package XDT patches `Web.config`.
   - **PackageReference:** XDT does not run — copy the module snippet from the package README into `Web.config`.
3. Put Contoso runtime keys (kill switch, optional labels) in **`Web.config`** for this process.

Optional Log4Net/NLog companion packages if you want `%apm_trace_id` / `${ContosoApmTraceId}` in UI logs.

---

## 5. Rebuild and deploy

1. Rebuild the woven class libraries (MSBuild 15+ / VS 2017+). Filter changes in `Directory.Build.props` apply on the next build.
2. Deploy updated DLLs with the WCF host and UI host as usual.
3. Confirm agent config travels with each host (`App.config` vs `Web.config`).
4. Align `Elastic.Apm` NuGet with the profiler version if you use both paths; pin `System.Diagnostics.DiagnosticSource` to **8.0.1** on .NET Framework (10.x breaks the profiler `BeginRequest` path).

---

## 6. Remove hand-written StartTransaction from Process

If Process/Validate methods still call `Agent.Tracer.StartTransaction`, **remove those wraps** after the weave is live. They create competing root transactions and break the WCF/HTTP waterfall.

Contoso with `StartTransactions=false` already starts a **child span** via `CurrentTransaction.StartSpan` (noop if no transaction). Prefer that over copy-paste try/catch/`End` in dozens of files.

Short-term manual fallback (only if a method is not woven yet):

```vb
Dim span = Agent.Tracer.CurrentTransaction?.StartSpan("SaveEntity", "app", "business")
Try
  ' existing logic
Catch ex As Exception
  span?.CaptureException(ex)
  Throw
Finally
  span?.End()
End Try
```

---

## 7. Verify spans in Kibana

1. Exercise a few high-value operations (search, save, get-by-id).
2. In Kibana → APM → service for the WCF host → Transactions: open a WCF operation.
3. Waterfall should show: **WCF/HTTP root** → Contoso business spans (`…Service.…`, `…Process.…`) → **SQL/EF**.
4. UI → WCF calls should link via distributed tracing when the agent is on both ends.

If business spans are missing: confirm the library rebuilt with Contoso props, type names match `Service$|Process$`, and `Contoso:Trace:Enabled` is not `false`.

---

## 8. Kill switch — Contoso:Trace:Enabled

Disable aspect work **without a rebuild** in the config the host process reads (`App.config` for WCF, `Web.config` for UI):

```xml
<add key="Contoso:Trace:Enabled" value="false" />
```

Optional: exclude one hot method without rebuilding:

```xml
<add key="Contoso:Trace:Exclude" value="MyCompany\.Services\.HotType\.TightLoop" />
```

---

## Quick checklist

| Layer | Action |
|---|---|
| Pack / feed | `Pack-And-Verify.ps1` → private feed |
| Business / Process / Services libs | `Contoso.Observability` + `Directory.Build.props` (`Service$|Process$`, `StartTransactions=false`) |
| WCF host | Agent in **`App.config`** — **no** `.Web` |
| ASP.NET UI | Agent + **`Contoso.Observability.Web`** / `Web.config` |
| Process code | Remove `StartTransaction` after weave |
| Ops / PII | Verify waterfall in Kibana; no raw PII labels |
| Rollback | `Contoso:Trace:Enabled=false` |

Deeper filters, labels, workers, and agent pins: [nuget-quickstart.md](nuget-quickstart.md). Pack/install overview: [nuget-how-to-get.md](nuget-how-to-get.md). Full pilot walkthrough: [customer-setup-guide.md](customer-setup-guide.md).
