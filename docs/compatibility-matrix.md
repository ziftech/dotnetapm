# Contoso.Observability — compatibility matrix

| Technology | Approach | Code change |
|---|---|---|
| ASP.NET MVC / Web API on .NET Framework 4.6.2+ | Profiler agent or EDOT zero-code, plus package in the business DLLs | None (package + rebuild) |
| App **without source** | Profiler agent or EDOT zero-code; `ApmContextHttpModule` and labels via `web.config` | None; no business-method spans |
| VB.NET libraries | Same package (generated `.vb` attribute) | None |
| Windows services / workers | Package with `ContosoTraceStartTransactions=true`, or `ApmEntryPoint` at the one entry method | None, or one line |
| WCF ⚠ | EDOT .NET has WCF instrumentation on .NET Framework; check the traditional agent's WCF coverage | None |
| .NET 8+ | Package 1.1.0+ (`lib/net8.0`) in the business libraries, Elastic APM agent 1.34.7 in the app | None (package + rebuild) |
| Angular v2–v16 | Elastic RUM agent (`@elastic/apm-rum-angular`), distributed tracing to the backend | A few lines in the app module |
| Classic ASP | Not .NET: IIS logs, IIS integration, synthetic monitors | None |

## Supported targets

| Project target | Package | Microsoft support |
|---|---|---|
| .NET Framework 4.6.2 | Supported (verified by `CleanVbLib462` in Pack-And-Verify) | **Ends January 12, 2027** |
| .NET Framework 4.7.x, 4.8, 4.8.1 | Supported (4.7.2 and 4.8 verified). Elastic recommends 4.7.2+ | Follows the Windows version it runs on |
| .NET Framework 4.6.1 and lower | **Not supported.** The Elastic APM .NET agent supports .NET Framework 4.6.2–4.8.1, and Elastic.Apm, MethodBoundaryAspect.Fody and System.Diagnostics.DiagnosticSource have no lower build | Ended April 26, 2022 (4.5.2, 4.6, 4.6.1) |
| .NET 10 | Supported from **1.1.0** (`lib/net8.0`; verified end to end against Elastic APM on 10.0.16) | Until November 14, 2028 (LTS) |
| .NET 8, 9 | Builds and runs with **1.1.0** (`CleanNet8App` in Pack-And-Verify; end to end on 8.0.33) | **Ended November 10, 2026**; Elastic's agent support follows Microsoft's |
| .NET 6 / 7, .NET Standard | **Not supported** (no matching `lib/` build) | Ended |

**Recommendation:** run .NET Framework apps on a 4.8 / 4.8.1 runtime and target 4.8 or later; move .NET 8 / 9 apps to .NET 10.

.NET Framework 4.x is an in-place update, so installing 4.8 / 4.8.1 on a server patches apps built for 4.6.x without a rebuild. A server's installed version is the `Release` value under `HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full`; 528040 or higher means 4.8+. Out-of-support runtimes keep running, but they get no security fixes or vendor support (Microsoft or Elastic). They are a common audit finding, and newer library versions gradually stop targeting them.

From 1.1.0 an unsupported target stops the build with one message, `CONTOSO001: Contoso.Observability supports .NET Framework 4.6.2-4.8.1 and .NET 8+ …`. Older packages instead showed MSB3274 and BC30002 / BC30661 / BC30456 (CS0246 in C#). Retarget the project, or remove the package from that library. The agent still covers it at the host level.

## Risks

- **"No code changes" still means a rebuild.** Vendor binaries and apps without source cannot be woven.
- Field-built **community sample**, not an Elastic-supported product — ownership must be agreed with the adopting team.
- **Fody / MethodBoundaryAspect** are MIT; Fody asks commercial users to back it on OpenCollective.
- **Broad filters can hit the 500-span cap.** Start with `*Service` types and widen.
- **Elastic.Apm NuGet must match the profiler version** (1.34.7 in the lab), or the DiagnosticSource conflict returns.
