# Contoso.Observability — compatibility matrix

| Technology | Approach | Code change |
|---|---|---|
| ASP.NET MVC / Web API on .NET Framework 4.6.2+ | Profiler agent or EDOT zero-code, plus package in the business DLLs | None (package + rebuild) |
| App **without source** | Profiler agent or EDOT zero-code; `ApmContextHttpModule` and labels via `web.config` | None; no business-method spans |
| VB.NET libraries | Same package (generated `.vb` attribute) | None |
| Windows services / workers | Package with `ContosoTraceStartTransactions=true`, or `ApmEntryPoint` at the one entry method | None, or one line |
| WCF ⚠ | EDOT .NET has WCF instrumentation on .NET Framework; check the traditional agent's WCF coverage | None |
| .NET Core / .NET 8 ⚠ | EDOT .NET (NuGet or zero-code) with `ActivitySource` backend; package may need a `netstandard2.0` target | None to minimal |
| Angular v2–v16 | Elastic RUM agent (`@elastic/apm-rum-angular`), distributed tracing to the backend | A few lines in the app module |
| Classic ASP | Not .NET: IIS logs, IIS integration, synthetic monitors | None |

## .NET Framework versions

| Project target | Status |
|---|---|
| 4.6.2 | Supported (verified by `CleanVbLib462` in Pack-And-Verify) |
| 4.7.x, 4.8, 4.8.1 | Supported (4.7.2 and 4.8 verified). Elastic recommends 4.7.2+ |
| 4.6.1 and lower | **Not supported.** The Elastic APM .NET agent supports .NET Framework 4.6.2–4.8.1, and Elastic.Apm, MethodBoundaryAspect.Fody and System.Diagnostics.DiagnosticSource have no lower build |
| .NET 8 / .NET Core | **Not supported yet.** The package has only a `lib/net462` build. On `net8.0` the generated `ContosoTrace.g.cs` compiles without a reference and fails with CS0246 (`Contoso`, `TraceAttribute`, `Trace`). Use the agent's automatic instrumentation; business spans need a `net8.0` build (settings via `appsettings.json`/env vars instead of `ConfigurationManager`) |

Below 4.6.2 the build shows MSB3274 for Contoso.Observability, MethodBoundaryAspect, Elastic.Apm and DiagnosticSource, then BC30002 / BC30661 / BC30456 in `ContosoTrace.g.vb` (CS0246 in C#). Retarget the project to 4.6.2+ and run `Update-Package -Reinstall`, or leave that library uninstrumented. The agent still covers it at the host level.

## Risks

- **"No code changes" still means a rebuild.** Vendor binaries and apps without source cannot be woven.
- Field-built **community sample**, not an Elastic-supported product — ownership must be agreed with the adopting team.
- **Fody / MethodBoundaryAspect** are MIT; Fody asks commercial users to back it on OpenCollective.
- **Broad filters can hit the 500-span cap.** Start with `*Service` types and widen.
- **Elastic.Apm NuGet must match the profiler version** (1.34.7 in the lab), or the DiagnosticSource conflict returns.
