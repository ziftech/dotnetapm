# Elastic APM .NET agent: ASPX pages on IIS and ASP.NET Core on .NET 8

How to attach and configure the Elastic APM .NET agent in two common cases: an ASPX (Web Forms) application on .NET Framework 4.6.2+ under IIS that produces no traces, and an ASP.NET Core .NET 8 application, which has no `Web.config` for settings. Written from Elastic's documentation and checked in this repo's lab (see [Lab status](#lab-status)).

**Short version**

- **ASPX (.NET Framework on IIS):** the most common cause is that only the `Elastic.Apm` package was added. That package is the API only and does not trace web requests by itself. A web request becomes a trace only when the agent is attached to IIS, either through the `ElasticApmModule` from `Elastic.Apm.AspNetFullFramework` (registered in `Web.config`) or through the profiler on the application pool. Work through the checklist in part 1, then read the agent log.
- **.NET 8:** there is no `Web.config` in the project because ASP.NET Core reads its settings from `appsettings.json` and environment variables. Put an `"ElasticApm"` section in `appsettings.json`, or set `ELASTIC_APM_*` environment variables, and call `builder.Services.AddAllElasticApm()` in `Program.cs`. Part 2 has the details.
- **Secret Token or API key:** Elastic Observability Serverless uses an **API key** (`ApiKey`). Leave `SecretToken` unset.
- **.NET 8 support:** Microsoft support for .NET 8 ended on **November 10, 2026**, and Elastic's agent support follows Microsoft's. Plan the move to **.NET 10**.

Versions in this doc: Elastic APM .NET agent **1.34.7** (the version this lab runs; newer releases exist), Contoso.Observability **1.1.0**.

---

## The four values, and where to get them (both apps)

| Value | Agent setting | Where to find it |
| --- | --- | --- |
| APM Server URL | `ServerUrl` | Kibana in the Serverless project: **Add data → Application → Elastic APM → .NET** tab. Use the full URL including `https://` and the port. |
| API key | `ApiKey` | Kibana: **Applications → Settings → Agent keys → Create APM agent key**. Tick **Ingest** (`event:write`) and **Agent configuration** (`config_agent:read`). The key is shown only once. On Serverless, creating keys needs the Editor role or higher. |
| Service name | `ServiceName` | Your choice, one per application, for example `Orders-Web` and `Orders-Api`. |
| Environment | `Environment` | Your choice, used the same way across all apps, for example `production`, `uat`, `dev`. |

**Secret Token versus API key.** The agent has two separate settings: `SecretToken` (`ELASTIC_APM_SECRET_TOKEN`) and `ApiKey` (`ELASTIC_APM_API_KEY`). Elastic's secret-token docs cover only stack deployments (Elastic Cloud Hosted, Elastic Cloud Enterprise, self-managed APM Server). Serverless has no APM Server; managed intake accepts API keys, which are enabled there by default. So on Serverless, set **`ApiKey`** to the agent key from Kibana and leave `SecretToken` out. If the key is put into `SecretToken` by mistake, intake rejects it and the agent log shows HTTP 401 errors.

---

## 1. ASPX pages (.NET Framework 4.6.2+ on IIS): no traces

Pick **one** way of attaching the agent per application:

- **NuGet route:** install `Elastic.Apm.AspNetFullFramework` 1.34.7 in the web application and register `ElasticApmModule` in `Web.config`. This needs a rebuild and redeploy.
- **Profiler route (zero code):** unzip `elastic_apm_profiler_1.34.7.zip` on the server and set the profiler environment variables on the application pool. No code or package changes. This lab also verifies it (see the [setup guide](customer-setup-guide.md)).

If you combine the two, Elastic requires the NuGet packages and the profiler zip to have exactly the same version.

### Checklist

Work top to bottom. Each item says what to check and how to fix it.

**1. The agent is actually attached (NuGet route).**

- The web project references **`Elastic.Apm.AspNetFullFramework`**, not only `Elastic.Apm`. After deployment, `bin\` contains `Elastic.Apm.AspNetFullFramework.dll` and `Elastic.Apm.dll`.
- The deployed `Web.config` registers the module under `system.webServer/modules` (the integrated-pipeline section, not the classic `system.web/httpModules`):

  ```xml
  <configuration>
    <system.webServer>
      <modules>
        <add name="ElasticApmModule"
             type="Elastic.Apm.AspNetFullFramework.ElasticApmModule, Elastic.Apm.AspNetFullFramework"
             preCondition="managedHandler" />
      </modules>
    </system.webServer>
  </configuration>
  ```

  `preCondition="managedHandler"` limits transactions to dynamic requests such as `.aspx`. Without it, the agent also creates transactions for static files (images, `.css`, `.js`).
- `Contoso.Observability.Web` (`ApmContextHttpModule`) is **not** the agent. It only adds context to the agent's transactions, so it needs `ElasticApmModule` or the profiler as well.
- If the app has its own `Elastic.Apm.Agent.Setup(...)` or other `Agent` calls in `Application_Start`, follow Elastic's pattern: `Agent.Setup(ElasticApmModule.CreateAgentComponents())`. Calling the API before the module starts makes the agent fail with `InstanceAlreadyCreatedException` ("The singleton APM agent has already been instantiated…").

**1b. The agent is actually attached (profiler route).** On the application pool (IIS Manager → Application Pools → the pool → Advanced Settings → Environment Variables, or `AppCmd.exe`), these are set: `COR_ENABLE_PROFILING=1`, `COR_PROFILER={FA65FE15-F085-4681-9B20-95E04F6C03CC}`, `COR_PROFILER_PATH=<folder>\elastic_apm_profiler.dll`, `ELASTIC_APM_PROFILER_HOME=<folder>`, `COMPlus_LoaderOptimization=1`. The pool identity must be able to read and execute that folder. Don't set them machine-wide, because that loads the profiler into every .NET process. The profiler doesn't support 32-bit processes (**Enable 32-Bit Applications** must be `False`) or web gardens (**Maximum Worker Processes** = 1).

**2. Application pool settings.** IIS Manager → Application Pools → the site's pool:

- **.NET CLR version:** `v4.0` (this is the CLR for all of .NET Framework 4.x).
- **Managed pipeline mode:** `Integrated`. The module does not run in Classic mode; the agent log then shows `PlatformNotSupportedException: This operation requires IIS integrated pipeline mode`. The same applies to IIS Express while debugging in Visual Studio (project properties, **Managed Pipeline Mode** = Integrated).
- The site's runtime is 4.6.2 to 4.8.1, and `Web.config` sets `<httpRuntime targetFramework="4.6.2" />` (or higher). Without `targetFramework`, ASP.NET runs in "quirks mode", which can lose transactions across `async` thread switches.

**3. Settings in `Web.config` `<appSettings>`.** The agent reads `<appSettings>` first and falls back to environment variables. Keys are case-sensitive and must keep the `ElasticApm:` prefix:

```xml
<appSettings>
  <add key="ElasticApm:ServerUrl"   value="https://<APM endpoint shown in Kibana>:443" />
  <add key="ElasticApm:ApiKey"      value="<agent key from Kibana>" />
  <add key="ElasticApm:ServiceName" value="Orders-Web" />
  <add key="ElasticApm:Environment" value="production" />
</appSettings>
```

- Copy the URL exactly as Kibana shows it. If `ServerUrl` is missing, the agent sends to `http://localhost:8200` and nothing arrives.
- To keep the key out of `Web.config`, leave `ElasticApm:ApiKey` out and set `ELASTIC_APM_API_KEY` on the application pool instead (same place as the profiler variables). A key in `Web.config` takes precedence over the environment variable.
- Make sure `ElasticApm:Enabled` and `ElasticApm:Recording` are not set to `false`, and that `ElasticApm:TransactionSampleRate` is not `0`.

**4. Binding redirects.** ASP.NET does not add binding redirects to `Web.config` on its own. If a redirect is missing or wrong, the module fails to load with a `FileLoadException` (check the Windows Application event log and the agent log). The rule is: redirect every platform assembly the agent brings in to the **exact assembly version in `bin\`**.

- Agent 1.34.7 on .NET Framework requires `System.Diagnostics.DiagnosticSource` **5.0.0 or later** (not 8.x). With only `Elastic.Apm.AspNetFullFramework` 1.34.7 installed, NuGet puts DiagnosticSource 5.0.0 in `bin\` and the redirect is `newVersion="5.0.0.0"`. The lab app ran that way.
- If DiagnosticSource 8.0.1 is installed (Contoso.Observability 1.1.0 pulls it in, or the project references it), the redirect is `newVersion="8.0.0.1"`. Elastic's ASP.NET setup page shows 8.0.0.1 because it documents the newest agent release, whose dependencies moved to the 8.x line.
- Check with PowerShell: `[Reflection.AssemblyName]::GetAssemblyName("<site>\bin\System.Diagnostics.DiagnosticSource.dll").Version`.
- Don't go to DiagnosticSource 10.x on .NET Framework; in the lab it broke the profiler's request path.

**5. Network reachability from the web server.** The agent needs outbound HTTPS to the APM URL. On the IIS server, in PowerShell:

```powershell
Test-NetConnection <apm-host> -Port 443
Invoke-WebRequest https://<apm-host>:443/ -UseBasicParsing
```

`Test-NetConnection` must show `TcpTestSucceeded : True`. If the server goes through a proxy or TLS inspection, allow the APM host there. A TLS-inspecting proxy causes certificate errors in the agent log.

**6. Turn on agent logging.** The two settings do different things:

- `ElasticApm:LogLevel` in `<appSettings>` (values `Critical`, `Error`, `Warning`, `Info`, `Debug`, `Trace`, `None`; default `Error`) sets the agent's level, but on .NET Framework it only writes to `System.Diagnostics.Trace`, which you don't see unless a trace listener or a tool such as DebugView is attached.
- **A log file is only written when it's enabled with environment variables.** Set these on the application pool:
  - `OTEL_LOG_LEVEL=debug` (older name `ELASTIC_APM_LOG_LEVEL=Debug` also works)
  - optional: `OTEL_DOTNET_AUTO_LOG_DIRECTORY=D:\Logs\ElasticApm`

  Files go to `C:\ProgramData\elastic\apm-agent-dotnet\logs` by default, named like `w3wp_<pid>_ad<n>_<timestamp>.agent.log`. The default folder was writable by a new application pool identity in the lab; if you point `OTEL_DOTNET_AUTO_LOG_DIRECTORY` elsewhere, grant the pool identity (for example `IIS AppPool\<PoolName>`) Modify on that folder. The first line of the file (`fileLogConfig - IsActive: 'True' … Level: 'Debug'`) confirms the setting was picked up. The agent does not write the API key to the log. Set the level back to `warn` or remove the variable afterwards, because `debug` adds overhead.

**7. Recycle and send traffic.** Changes to `Web.config` restart the app on their own, but application-pool environment variables only apply to a new worker process. Stopping and starting the application pool was enough in the lab; Elastic's docs recommend restarting IIS: `Stop-Service WAS -Force; Start-Service W3SVC` (or `iisreset`). Then open a few `.aspx` pages and wait about a minute. Data shows up under **Applications → Service inventory** in Kibana, filtered by the environment selector at the top.

**8. Read the log.** What to look for:

| In the agent log | Meaning |
| --- | --- |
| No log file at all, after step 6 | The agent never loaded: module not registered, Classic pipeline, missing DLL or `FileLoadException`, or (profiler route) wrong variables or pool not restarted |
| `401` / `403` from the intake | Wrong or revoked key, key without the **Ingest** privilege, or the key was put in `SecretToken` |
| Connection refused, timeout, DNS failure | Network or proxy (step 5), or `ServerUrl` still `http://localhost:8200` |
| Certificate / TLS errors | TLS-inspecting proxy, or an outdated root certificate store on the server |
| `PlatformNotSupportedException … integrated pipeline mode` | Pool in Classic mode (step 2) |
| `LegacyAspNetSynchronizationContext` warning | Quirks mode, missing `httpRuntime targetFramework` (step 2) |
| `InstanceAlreadyCreatedException` | The agent is set up twice (step 1) |
| Transactions logged as captured, nothing in Kibana | Check the environment selector and time range in Kibana, and that `ServiceName` is what you expect |
| `FailedToFetchConfigException: HTTP status code is Not Found (404) … old (pre 7.3) version` | Harmless for data. The lab's Serverless intake answered the central-configuration request with 404 while traces arrived normally. Set `ElasticApm:CentralConfig` to `false` to silence it if you don't use central configuration |
| `Process does not have permissions to read performance counters`, `System metrics won't be collected` | Traces are fine; only system CPU metrics are missing. Add the pool identity to the local **Performance Monitor Users** group if you want them |

### What to collect when asking for help

1. The **agent log file** from `C:\ProgramData\elastic\apm-agent-dotnet\logs` with `OTEL_LOG_LEVEL=debug`, covering app start through the first few `.aspx` requests. Check it for keys or personal data before sending.
2. The **`Web.config` snippets** with secrets replaced by `***`: `<appSettings>` (the `ElasticApm:*` keys), `system.webServer/modules`, `<httpRuntime>` and the `<runtime>` binding redirects.
3. **IIS details:** IIS version, the pool's .NET CLR version, managed pipeline mode, **Enable 32-Bit Applications**, **Maximum Worker Processes**, and which route is used (NuGet module or profiler). If profiler: the pool's environment-variable names (values redacted).
4. The **package list** of the web project (`packages.config` or `PackageReference`), to confirm `Elastic.Apm.AspNetFullFramework` 1.34.7 is there.
5. The output of `Test-NetConnection <apm-host> -Port 443` from the web server.
6. Any `FileLoadException` or ASP.NET errors from the Windows **Application** event log around the time the app starts.

---

## 2. .NET 8: where the configuration goes

ASP.NET Core doesn't use `Web.config` for application settings. The agent reads its settings through the standard .NET configuration system (`IConfiguration`), and then, for anything not found there, from `ELASTIC_APM_*` environment variables. Use either of the two options below.

### Option A: `appsettings.json`

```json
{
  "Logging": {
    "LogLevel": {
      "Default": "Warning",
      "Elastic.Apm": "Warning"
    }
  },
  "ElasticApm": {
    "ServerUrl": "https://<APM endpoint shown in Kibana>:443",
    "ApiKey": "<agent key from Kibana>",
    "ServiceName": "Orders-Api",
    "Environment": "production"
  }
}
```

- With `AddAllElasticApm()`, the agent's own log level is controlled by `Logging:LogLevel:Elastic.Apm`, not by `ElasticApm:LogLevel`. Raise it to `Debug` while troubleshooting.
- If `Environment` is not set, the agent uses the ASP.NET Core environment name (`ASPNETCORE_ENVIRONMENT`, for example `Production`). Set it explicitly so it matches the .NET Framework apps.
- `appsettings.Production.json` and other environment-specific files work the usual way.
- Prefer keeping `ApiKey` out of the file (Option B for the key only).

### Option B: environment variables

| Setting | Agent variable | .NET configuration form (also works) |
| --- | --- | --- |
| Server URL | `ELASTIC_APM_SERVER_URL` | `ElasticApm__ServerUrl` |
| API key | `ELASTIC_APM_API_KEY` | `ElasticApm__ApiKey` |
| Service name | `ELASTIC_APM_SERVICE_NAME` | `ElasticApm__ServiceName` |
| Environment | `ELASTIC_APM_ENVIRONMENT` | `ElasticApm__Environment` |

Precedence: anything in `IConfiguration` (`appsettings*.json`, `ElasticApm__*` variables, command line) wins over `ELASTIC_APM_*` variables. So if a value is in `appsettings.json`, an `ELASTIC_APM_*` variable with a different value is ignored. Pick one place per setting.

### Where to set them, by hosting model

**Hosted in IIS (ASP.NET Core Module).** The project has no `web.config`, but publishing creates one in the publish output. That file only configures IIS to start the app. Choose one:

- **`appsettings.json`** in the site folder, next to the app's DLL. This is the simplest option.
- **`environmentVariables` in the published `web.config`**, inside the `aspNetCore` element:

  ```xml
  <aspNetCore processPath="dotnet" arguments=".\Orders.Api.dll" hostingModel="inprocess">
    <environmentVariables>
      <environmentVariable name="ELASTIC_APM_SERVICE_NAME" value="Orders-Api" />
      <environmentVariable name="ELASTIC_APM_ENVIRONMENT"  value="production" />
    </environmentVariables>
  </aspNetCore>
  ```

  To keep this across publishes, add a `web.config` to the project with these lines. Publish then updates `processPath` and `arguments` and leaves the rest alone. Don't put the API key here if `web.config` is in source control.
- **Application pool environment variables** (IIS 10+): IIS Manager → Application Pools → the pool → Advanced Settings → Environment Variables, or `AppCmd.exe`. This is the best place for `ELASTIC_APM_API_KEY`, because it stays on the server. Then run `iisreset` or `Stop-Service WAS -Force; Start-Service W3SVC`.

  For .NET 8 the pool's **.NET CLR version** should be **No Managed Code**.

**Windows service** (`UseWindowsService()`): `appsettings.json` next to the `.exe` (a Windows service's content root is the app folder). For environment variables, use the service's `Environment` registry value, then restart the service:

```powershell
Set-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\<service-name> -Name Environment -Value ([string[]]@(
  "ELASTIC_APM_SERVER_URL=https://<apm-host>:443",
  "ELASTIC_APM_API_KEY=<agent key>",
  "ELASTIC_APM_SERVICE_NAME=Orders-Api",
  "ELASTIC_APM_ENVIRONMENT=production"))
Restart-Service <service-name>
```

**Kestrel on its own** (`dotnet Orders.Api.dll` or the `.exe`): `appsettings.json` is read from the content root, which is the current working directory. Start the app from its own folder, or the file isn't found. Environment variables go in the shell or script that starts the process, or in the service manager (systemd `EnvironmentFile`, a container's environment, and so on).

### Implementation steps (.NET 8, NuGet route)

1. Add the package to the **web application** (the host project, not a class library):

   ```powershell
   dotnet add package Elastic.Apm.NetCoreAll --version 1.34.7
   ```

2. In `Program.cs` (minimal hosting), add one line before `Build()`:

   ```csharp
   var builder = WebApplication.CreateBuilder(args);

   builder.Services.AddAllElasticApm();

   // existing service registrations ...

   var app = builder.Build();
   // existing pipeline ...
   app.Run();
   ```

   `AddAllElasticApm()` is in the `Microsoft.Extensions.DependencyInjection` namespace, so no extra `using` is needed. It turns on ASP.NET Core request tracing, outgoing HTTP calls, Entity Framework Core and the other built-in integrations. Don't also call the old `app.UseAllElasticApm(...)`; it's obsolete, and setting the agent up twice causes `InstanceAlreadyCreatedException`.

3. Add the settings (Option A or B above).
4. Publish and deploy, restart the site or service, send a few requests, and check **Applications → Service inventory** in Kibana for `Orders-Api`.
5. If nothing shows up, set `"Elastic.Apm": "Debug"` under `Logging:LogLevel`. The agent then logs through the app's normal logging (console, or the ASP.NET Core Module stdout log on IIS if `stdoutLogEnabled="true"`). Alternatively, set `OTEL_LOG_LEVEL=debug` to get a file in `C:\ProgramData\elastic\apm-agent-dotnet\logs`, as for the ASPX app (named `dotnet_<pid>_…agent.log` when started with `dotnet`, or after the `.exe` / `w3wp` process otherwise). The table in part 1, step 8 applies here too.

### Alternative: zero-code profiler on .NET 8

There are no code changes and no NuGet packages. Unzip `elastic_apm_profiler_1.34.7.zip` on the server and set these on the application pool (IIS) or the service's `Environment` registry value: `CORECLR_ENABLE_PROFILING=1`, `CORECLR_PROFILER={FA65FE15-F085-4681-9B20-95E04F6C03CC}`, `CORECLR_PROFILER_PATH=<folder>\elastic_apm_profiler.dll`, `ELASTIC_APM_PROFILER_HOME=<folder>`, plus `ELASTIC_APM_SERVER_URL`, `ELASTIC_APM_API_KEY`, `ELASTIC_APM_SERVICE_NAME`, `ELASTIC_APM_ENVIRONMENT`. These are `CORECLR_*`, not the `COR_*` names used on .NET Framework. Restart IIS or the service afterwards. Use either this or `AddAllElasticApm()` for an app; if both are used, the versions must match exactly. Elastic's profiler page states that .NET 8 is no longer supported (see below), though the profiler still works on it for now.

### Optional: Contoso.Observability 1.1.0 for business-method spans

The agent alone gives requests, outgoing HTTP calls, SQL and errors. To also see named spans for business methods (for example `IndividualService.SaveIndividual`):

- `dotnet add package Contoso.Observability --version 1.1.0 --source <folder-or-feed>` on the **business libraries**. NuGet picks the .NET 8 build.
- In a web app, leave `ContosoTraceStartTransactions` at `false` so the spans sit under the agent's request transactions.
- Kill switch without a rebuild: environment variable `Contoso__Trace__Enabled=false`. On .NET 8, `web.config` and `appsettings.json` are not read for this switch.
- It's a community sample (MIT), not an Elastic-supported product. Full steps are in the [setup guide](customer-setup-guide.md#step-3-configure-the-application-host) (".NET 8 applications").

### .NET 8 support status

Microsoft support for .NET 8 (and .NET 9) **ended on November 10, 2026**. Elastic's agent support follows Microsoft's: the docs now say .NET 8 is no longer supported and recommend upgrading to .NET 10 or later. Nothing stops working on that date, but the runtime gets no more security fixes, and Elastic acts on agent issues on .NET 8 only if they also happen on a supported runtime.

**Recommendation:** retarget to **.NET 10** (LTS, supported until November 2028): set `<TargetFramework>net10.0</TargetFramework>`, update the `Microsoft.*` packages, test. The steps in part 2 are the same on .NET 10, and Contoso.Observability 1.1.0 is lab-verified there.

---

## Lab status

Run on December 15, 2026 (about 12:12–12:19 UTC+4) on the lab VM (Windows Server 2022, IIS 10, .NET Framework 4.8.4813, .NET 8.0.33 runtime), sending to the lab's Elastic Observability Serverless project with an APM agent key. Every trace ID below was found in `traces-apm*` with `agent.version` 1.34.7 and `service.environment` `lab`.

| Check | Result | Example trace IDs |
| --- | --- | --- |
| ASPX on .NET Framework (`<httpRuntime targetFramework="4.6.2" />`, Integrated pool, CLR v4.0), `Elastic.Apm.AspNetFullFramework` 1.34.7, `ElasticApmModule` in `system.webServer/modules`, settings in `<appSettings>`. Service `lab-aspx-module`, transactions `GET /aspxmod/Default.aspx`, framework `ASP.NET` | Traces arrive (24 transactions over 4 runs) | `aedba4a564fcd2f4479c98bfc02902c0`, `3100644f01c33ab00ae0afa87e813754`, `d19644fcdd837bc63244f134ef3b9d62` |
| `ElasticApm:LogLevel=Debug` in `Web.config`, no pool environment variables | Traces sent, **no log file anywhere** | (first row's first two IDs) |
| `ELASTIC_APM_LOG_LEVEL=Debug` on the pool | `w3wp_<pid>_ad2_<ts>.agent.log` written at Debug level | `d19644fcdd837bc63244f134ef3b9d62` |
| `OTEL_LOG_LEVEL=debug` on the pool | File written at Debug level | `1990547c43965b03e0a143770d93e1a9` |
| `OTEL_LOG_LEVEL=debug` plus `OTEL_DOTNET_AUTO_LOG_DIRECTORY=<folder>` | File written in that folder | `69ce339580f3ce501f9f258ff273b109` |
| ASP.NET Core on .NET 8.0.33 (Kestrel), `Elastic.Apm.NetCoreAll` 1.34.7, `builder.Services.AddAllElasticApm()`, **`appsettings.json` only**. Service `lab-net8-appsettings` | Traces arrive; `Logging:LogLevel:Elastic.Apm=Debug` gives agent debug lines on the console | `9acbd53c32ce04514508eacda010318d`, `0194c2a0057995f84c9639fede9474ab` |
| Same app, **`ELASTIC_APM_*` environment variables only**. Service `lab-net8-envvars` | Traces arrive | `26f50044c82148fd19043ebd180964fc`, `b5be0da862839b1eb1908887fc0b20fb` |
| Precedence: `ElasticApm:ServiceName` in `appsettings.json` and a different `ELASTIC_APM_SERVICE_NAME` | `appsettings.json` wins (`lab-net8-precedence-json`; the env-var name got no data) | `9f6df030e939e799d9f10bde3ae794a1` |
| .NET 8 with `OTEL_LOG_LEVEL=debug` | `dotnet_<pid>_ad1_<ts>.agent.log` written | `9744a935a4be0096a0f06de048410d30` |

- **Also verified earlier:** IIS + profiler agent 1.34.7 on .NET Framework with API-key connection and service naming; Contoso.Observability 1.1.0 on .NET 8.0.33 and .NET 10.0.16.
- **Not lab-run:** .NET 8 hosted in IIS (the lab VM has no ASP.NET Core Hosting Bundle, and installing it is a machine-wide change), the Windows-service variant, the `SecretToken`-instead-of-`ApiKey` 401, and the profiler on .NET 8 for this reply. Those parts come from Elastic and Microsoft docs.

## Sources (Elastic docs, current)

- ASP.NET setup (module, integrated pipeline, quirks mode, binding redirects): https://www.elastic.co/docs/reference/apm/agents/dotnet/setup-asp-dot-net
- Configuration on ASP.NET (`Web.config` first, then environment variables): https://www.elastic.co/docs/reference/apm/agents/dotnet/configuration-on-asp-net
- ASP.NET Core setup (`Elastic.Apm.NetCoreAll`, `AddAllElasticApm()`): https://www.elastic.co/docs/reference/apm/agents/dotnet/setup-asp-net-core
- Configuration on ASP.NET Core (`appsettings.json`, precedence, `Logging:LogLevel:Elastic.Apm`): https://www.elastic.co/docs/reference/apm/agents/dotnet/configuration-on-asp-net-core
- Reporter options (`ServerUrl`, `SecretToken`, `ApiKey`): https://www.elastic.co/docs/reference/apm/agents/dotnet/config-reporter
- Core options (`ServiceName`, `Environment`, `Enabled`, `Recording`, `TransactionSampleRate`): https://www.elastic.co/docs/reference/apm/agents/dotnet/config-core
- `LogLevel`: https://www.elastic.co/docs/reference/apm/agents/dotnet/config-supportability
- Troubleshooting (global log file, `InstanceAlreadyCreatedException`, Classic pipeline, IIS Express): https://www.elastic.co/docs/troubleshoot/observability/apm-agent-dotnet/apm-net-agent
- Profiler (IIS / Windows service variables, .NET 8 status, 32-bit and web garden limits): https://www.elastic.co/docs/reference/apm/agents/dotnet/setup-auto-instrumentation
- API keys (Serverless: enabled by default, Editor role): https://www.elastic.co/docs/solutions/observability/apm/api-keys
- Secret token (applies to stack deployments): https://www.elastic.co/docs/solutions/observability/apm/secret-token
- Microsoft, ASP.NET Core `web.config` (generated on publish, `environmentVariables`): https://learn.microsoft.com/aspnet/core/host-and-deploy/iis/web-config
