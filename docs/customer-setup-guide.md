# Business-method tracing with one NuGet package — setup guide

## What you get

Your developers add one NuGet package to each business library and rebuild. Public methods in those libraries then show up as spans inside the existing Elastic APM transactions. No method bodies, controllers or `Global.asax` files are edited.

| What changes | Where | Effort |
| --- | --- | --- |
| Package reference | Each business class library (C# or VB.NET) | Once per project |
| Filter settings (what to trace) | One `Directory.Build.props` next to the solution | Once per solution |
| A few `appSettings` entries and one HTTP module | The host's `web.config` (or `.exe.config` for a Windows service) | Once per application |
| Source code | Nothing | None |

The package does the work at build time: it adds the tracing calls to the compiled DLL. That is why a rebuild is needed, and why applications with no source code use the agent-only setup instead (see the last section).

This repository holds the source and the package build scripts. It is a sample owned by your team once adopted, not an Elastic-supported product; MIT licence.

## Before you start

- [ ] .NET Framework 4.6.2 or later (4.7.2+ recommended).
- [ ] Visual Studio 2017+ or Build Tools (MSBuild 15+) on developer machines and the build server.
- [ ] Elastic APM .NET agent **1.34.7** already running on the IIS servers (profiler setup). The package pins the same version; a mismatch causes assembly conflicts.
- [ ] A place to host the packages: an internal NuGet feed (Azure Artifacts, Nexus, ProGet) or a shared folder.
- [ ] One pilot application with source code, to validate before rolling out.

## Step 1: Build the packages once

One engineer builds the packages and publishes them to the internal feed. Application teams only consume them.

1. Clone the repository on a Windows machine with Build Tools:

   ```powershell
   git clone https://github.com/ziftech/dotnetapm.git
   cd dotnetapm
   ```

2. Build, pack and self-test in one command:

   ```powershell
   .\scripts\Pack-And-Verify.ps1 -Configuration Release
   ```

   It builds the libraries, writes four packages to `.\artifacts`, then installs them into three sample projects (C#, VB.NET, SDK-style) that contain no tracing code, and checks that their methods were traced. It stops with `WEAVE_FAIL` if anything is wrong.

3. Publish the packages to your feed:

   ```powershell
   nuget push .\artifacts\*.nupkg -Source <your-feed-url> -ApiKey <key>
   ```

   For a shared folder, copy the `.nupkg` files there and add the folder as a package source in Visual Studio.

| Package | Install it in | Needed? |
| --- | --- | --- |
| `Contoso.Observability` | Every business library you want traced | Yes |
| `Contoso.Observability.Web` | The ASP.NET / IIS web application only (not a non-HTTP WCF host) | Yes for ASP.NET UI hosts |
| `Contoso.Observability.Log4Net` | The application that configures log4net | Only if you use log4net |
| `Contoso.Observability.NLog` | The application that configures NLog | Only if you use NLog |

Keep the package names and version **1.0.2** for the pilot (1.0.1 fixed VB `ContosoTrace.g.vb` binding to `System.Diagnostics.Trace`; 1.0.2 builds the assemblies against .NET Framework 4.6.2 and adds the VB `mscorlib` reference Fody needs). Renaming them (for example to your company prefix) is possible later but touches the package files and the verify script together.

## Step 2: Add the package to your business libraries

1. In Visual Studio, add your feed as a package source.
2. For each business library (service layer, business logic layer), install the package. In the Package Manager Console:

   ```powershell
   Install-Package Contoso.Observability -ProjectName <YourLibrary>
   ```

   This works for both packages.config and PackageReference projects. Skip contract/model and data-access (Entity Framework) projects: SQL calls are already captured by the agent.

3. Choose what to trace in **one file** next to your `.sln`, named `Directory.Build.props`. Every project in the folder picks it up:

   ```xml
   <Project>
     <PropertyGroup>
       <!-- Trace classes in your company namespace whose name ends with Service or Manager -->
       <ContosoTraceNamespaceFilter>^Contoso\.Shipments</ContosoTraceNamespaceFilter>
       <ContosoTraceTypeFilter>(Service|Manager)$</ContosoTraceTypeFilter>
     </PropertyGroup>
   </Project>
   ```

4. Rebuild. If the build creates a `FodyWeavers.xml` file in a project, commit it.

## Choose which methods are traced

You decide at three levels: build-time filters choose which methods get tracing, an optional attribute opts one class or method out, and a `web.config` setting skips methods at runtime.

**1. Build-time filters (main control, no code)**

A method is traced only when it matches **all four** filters. Set them in `Directory.Build.props` for the whole solution, or in one project's `.csproj` to override it there.

| Filter | Matches against | Default |
| --- | --- | --- |
| `ContosoTraceNamespaceFilter` | Namespace of the class | The project's root namespace |
| `ContosoTraceTypeFilter` | Class name | Every class |
| `ContosoTraceMethodFilter` | Method name | Every method except getters, setters, constructors, `ToString`, `Equals`, `GetHashCode` |
| `ContosoTraceVisibility` | Method visibility | `Public` |

Filters are regular expressions and case-sensitive. `$` means "ends with", `^` "starts with", `\.` a literal dot.

Examples, each a `<PropertyGroup>` entry in `Directory.Build.props`:

```xml
<!-- Only service classes -->
<ContosoTraceTypeFilter>Service$</ContosoTraceTypeFilter>

<!-- Service and manager classes in two namespaces -->
<ContosoTraceNamespaceFilter>^Contoso\.Shipments\.(Services|Business)</ContosoTraceNamespaceFilter>
<ContosoTraceTypeFilter>(Service|Manager)$</ContosoTraceTypeFilter>

<!-- Only methods whose name starts with Search, Get, Save or Delete -->
<ContosoTraceMethodFilter>^(Search|Get|Save|Delete)</ContosoTraceMethodFilter>

<!-- No tracing in this project (put it in that project's .csproj) -->
<ContosoTraceEnabled>false</ContosoTraceEnabled>
```

Setting `ContosoTraceMethodFilter` replaces the default, so write a pattern that does not match getters or setters (as the example above does). Don't put `$(` inside a pattern: MSBuild reads it as a variable.

**2. Opt one class or method out (optional, one line of code)**

Add `[DisableWeaving]` (VB: `<DisableWeaving>`) from `MethodBoundaryAspect.Fody.Attributes` above a class or method that is too small or too frequent to be worth a span.

**3. Skip methods at runtime (no rebuild)**

```xml
<add key="Contoso:Trace:Exclude" value="PricingService\.CalculateLine|AuditService\..*" />
```

The value is matched against `ClassName.MethodName`. Matching methods still contain the tracing code but create no spans. `Contoso:Trace:Enabled=false` switches all of it off.

**Start small:** trace the entry points of the business layer first (typically 5 to 20 spans per request), then widen where a slow request shows a gap. Each request keeps at most 500 spans.

## Step 3: Configure the application host

Settings go in the config file of the process that runs the code: the IIS site's `web.config`, or `<service>.exe.config` for a Windows service. A class library's own `App.config` is ignored at runtime.

**IIS web application or IIS-hosted WCF service**

1. Install `Contoso.Observability.Web` in the web project. On packages.config projects it edits `web.config` for you. On PackageReference projects, paste the block below yourself.
2. Set a unique service name for each application. This matters when several apps share one application pool:

   ```xml
   <configuration>
     <appSettings>
       <add key="ElasticApm:ServiceName" value="ShipmentsWeb" />
       <add key="Contoso:Trace:Enabled" value="true" />
     </appSettings>
     <system.webServer>
       <modules>
         <add name="ContosoApmContext"
              type="Contoso.Observability.ApmContextHttpModule, Contoso.Observability.Web"
              preCondition="managedHandler" />
       </modules>
     </system.webServer>
   </configuration>
   ```

3. Optional: copy request values into the trace as labels, without code. Each value lists where to read it from (`form:`, `query:`, `header:`, `route:`); the first non-empty one wins:

   ```xml
   <add key="Contoso:Labels:tracking_id" value="form:trackingId|query:trackingId" />
   ```

   Don't label personal data such as email addresses or mobile numbers.

**Log correlation (optional)**

Full walkthrough, including the Elastic connection and log shipping with Elastic Agent: [APM config + log correlation](apm-config-and-log-correlation.md).

Install the log4net or NLog package in the application and add the trace ID to the log pattern. In Kibana you can then jump from a trace to its log lines.

- log4net (version 2.0.17 or later): register the converter in the layout, then use it in the pattern:

  ```xml
  <layout type="log4net.Layout.PatternLayout">
    <converter>
      <name value="apm_trace_id" />
      <type value="Contoso.Observability.ApmTraceIdPatternConverter, Contoso.Observability.Log4Net" />
    </converter>
    <conversionPattern value="%date %-5level %logger trace.id=%apm_trace_id - %message%newline" />
  </layout>
  ```

- NLog (version 5 or later): register the extension in `NLog.config`, then add `trace.id=${ContosoApmTraceId}` to the target's `layout`:

  ```xml
  <extensions>
    <add assembly="Contoso.Observability.NLog" />
  </extensions>
  ```

**Windows service or worker**

In the service's own project, set `ContosoTraceStartTransactions` to `true` so each traced entry method starts its own transaction. Configure the agent for the service with environment variables, as described in [Configuration for Windows services](https://www.elastic.co/docs/reference/apm/agents/dotnet/configuration-for-windows-services).

## Step 4: Check it works

1. Deploy, recycle the application pool and send a few requests.
2. In Kibana, open **Observability → APM → Services** and pick your service name.
3. Open a transaction and its trace waterfall. Your business methods appear as spans named `ClassName.MethodName`, between the request and the SQL or HTTP calls.
4. If you added log correlation, open **Logs** from the transaction and confirm the lines carry the same `trace.id`.

| You see | Likely cause | Fix |
| --- | --- | --- |
| Service appears, no business spans | Filters don't match your class names | Check `ContosoTraceNamespaceFilter` and `ContosoTraceTypeFilter`, rebuild |
| All apps under one service name | `ElasticApm:ServiceName` missing in an app | Add it to each app's `web.config` |
| Assembly load error for `System.Diagnostics.DiagnosticSource` | Missing binding redirect | Redirect to version `8.0.0.1` in `web.config` |
| Traces cut off on long requests | 500-span limit reached | Narrow the type filter, or exclude hot methods |
| VB.NET project fails to build: `Fody: Could not find 'System.Object'` | Package 1.0.1 or earlier: VB projects do not pass mscorlib to the build-time tracer | Update to 1.0.2+ (adds it automatically), or add `<Reference Include="mscorlib" />` to the `.vbproj` |
| .NET 4.6.2 project: `BC30002 Type 'Global.Contoso.Observability.TraceAttribute' is not defined` and warning MSB3274 | Package 1.0.1 or earlier ships a DLL built for 4.8 | Update to 1.0.2+ |
| `BC30456 'MethodBoundaryAspect' is not a member of 'Global'` with BC30002 / BC30661, and MSB3274 "built against v4.6.2" | Project targets .NET Framework 4.6.1 or lower, which the agent and its dependencies don't support | Retarget to 4.6.2+ (4.7.2+ recommended) and `Update-Package -Reinstall`, or don't install the package in that library |
| .NET 8 project: `CS0246 The type or namespace name 'Contoso' / 'TraceAttribute' could not be found` in `ContosoTrace.g.cs` | The package is .NET Framework-only; on .NET 8 the build step runs but no DLL is referenced | Remove the package from .NET 8 projects; the agent still instruments them automatically |
| No trace IDs in NLog lines | NLog 5 does not load extensions automatically | Register `Contoso.Observability.NLog` under `<extensions>` in `NLog.config` |

## Runtime controls and special cases

**Change behaviour without a rebuild** (edit `web.config`; IIS recycles the app automatically):

```xml
<!-- Turn business-method tracing off -->
<add key="Contoso:Trace:Enabled" value="false" />
<!-- Skip a noisy method (regular expression over ClassName.MethodName) -->
<add key="Contoso:Trace:Exclude" value="PricingService\.CalculateLine" />
```

Sampling rate and the span limit can also be changed centrally in Kibana under **APM → Settings → Agent configuration**, without touching servers.

| Application type | Approach | Code change |
| --- | --- | --- |
| ASP.NET MVC / Web API with source | This guide | None |
| WCF service hosted in IIS | This guide; agent owns the root — keep `ContosoTraceStartTransactions=false` on libraries | None |
| WCF service hosted as a Windows service | Agent in `App.config`; weave libraries with `StartTransactions=false`. Do **not** install `.Web`. See [wcf-aspnet-nuget-guide.md](wcf-aspnet-nuget-guide.md) | None |
| Worker with no agent root transaction | Set `ContosoTraceStartTransactions=true` in that worker project only | None |
| Application without source code | Agent only: requests, SQL, HTTP calls, errors; no business-method spans | None |
| Angular front end | Elastic RUM agent, linked to the back-end trace | A few lines in the app module |
| Classic ASP | IIS logs and IIS metrics | None |

**Good to know**

- A rebuild is required: the package works at build time, so it can't be applied to binaries you don't build.
- Keep the agent and the package on the same Elastic APM version (1.34.7). Upgrade both together.
- Business failures returned as a value (for example a response object with a failure flag) are not reported as errors; only exceptions are.

Related: [How to get the packages](nuget-how-to-get.md) · [APM config + log correlation](apm-config-and-log-correlation.md) · [WCF + ASP.NET estate guide](wcf-aspnet-nuget-guide.md) · [NuGet quickstart (reference)](nuget-quickstart.md) · [Compatibility matrix](compatibility-matrix.md)
