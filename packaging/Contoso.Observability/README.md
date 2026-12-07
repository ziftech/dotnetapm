# Contoso.Observability

Adds build-time business-method spans to .NET Framework class libraries (C# / VB).

## Install

**packages.config:** `nuget install Contoso.Observability -Source <feed>`

**PackageReference:** `dotnet add package Contoso.Observability`

## MSBuild properties

| Property | Default | Purpose |
|---|---|---|
| `ContosoTraceEnabled` | `true` | Master switch for weaving |
| `ContosoTraceNamespaceFilter` | `^$(RootNamespace)` | Namespace regex |
| `ContosoTraceTypeFilter` | `.` | Type-name regex |
| `ContosoTraceMethodFilter` | excludes getters/setters/ctors/`ToString`/`Equals`/async state machine | Method-name regex |
| `ContosoTraceVisibility` | `Public` | `MulticastAttributes` value |
| `ContosoTraceStartTransactions` | `false` | Allow aspect to start root txs (workers) |
| `ContosoTraceSkipGeneration` | `false` | Skip generated `[assembly: Trace]` if you author it yourself |

### VB.NET note (1.0.1+)

Generated `ContosoTrace.g.vb` uses `Global.Contoso.Observability.TraceAttribute`. Do not shorten that to bare `Trace`: Framework VB projects almost always have project-level `Imports System.Diagnostics`, and bare `Trace` binds to `System.Diagnostics.Trace` → BC31504 / BC30661.

### .NET Framework 4.6.2 and VB/Fody (1.0.2+)

- `lib/net462` assemblies are built against 4.6.2. Earlier builds targeted 4.8, so 4.6.2 projects dropped the reference (MSB3274) and failed with BC30002 on `TraceAttribute`.
- VB projects get `<Reference Include="mscorlib" />` added at build time when missing; without it Fody fails with `Could not find 'System.Object'`. Opt out with `ContosoTraceAddMscorlib=false`.

## Runtime appSettings

- `Contoso:Trace:Enabled` — kill switch without rebuild
- `Contoso:Trace:Exclude` — regex over `Type.Method`

## Supportability

Community sample owned by the adopting team — not an Elastic-supported product.
