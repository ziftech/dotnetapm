# Service details, Elastic connection, and log correlation

This covers four things for a typical estate with an ASP.NET UI (`Web.config`) and a WCF service:

1. Naming each application in Elastic.
2. Connecting the agent to Elastic.
3. Putting trace IDs into your logs.
4. Shipping those logs so Kibana can jump from a trace to its log lines.

Nothing here needs code changes. Everything is configuration in the **host** application, plus one NuGet package for logging.

## Where the settings go

The agent reads its settings from the config file of the **process that runs the code**, never from a class library's `App.config`:

| Application | Config file |
| --- | --- |
| ASP.NET UI (IIS) | the site's `Web.config` |
| WCF hosted in IIS (`.svc`) | that site's `Web.config` |
| WCF hosted as a Windows service / console | `<YourService>.exe.config` (the built `App.config`) |

The agent first looks for a setting in `<appSettings>`. If the setting isn't there, it falls back to environment variables (for example on the IIS application pool). If you set the same value in both places, the config file wins.

## 1. Service details

Give each deployable its own name so the UI and the WCF service show up as two services, linked by distributed tracing:

```xml
<appSettings>
  <add key="ElasticApm:ServiceName"    value="Shipments-WCF" />   <!-- UI: Shipments-UI -->
  <add key="ElasticApm:Environment"    value="production" />        <!-- production / uat / dev -->
  <add key="ElasticApm:ServiceVersion" value="2.3.0" />             <!-- your release number -->
  <add key="ElasticApm:GlobalLabels"   value="team=shipments,dc=east" />  <!-- optional -->
</appSettings>
```

- **`ServiceName`** must be unique per application, even when several apps share an application pool. Use letters, digits, `-`, `_` and spaces. If you leave it unset, the agent invents a name from IIS, which is usually unhelpful.
- **`Environment`** is the filter at the top of every APM page in Kibana. Use the same values across all apps.
- **`ServiceVersion`** lets Kibana compare latency and errors before and after a deployment.

## 2. Elastic connection

You need two values from your Elastic deployment:

- **APM Server URL:** in Kibana, open **Observability → Applications → Add data → .NET** (or, in Elastic Cloud, the deployment's **Manage → Application endpoints → APM**). It looks like `https://<id>.apm.<region>.cloud.es.io:443`.
- **API key:** in Kibana, open **Applications → Settings → Agent keys → Create APM agent key**. Tick **Agent configuration** (read) and **Ingest** (write). Create one key per environment.

```xml
<appSettings>
  <add key="ElasticApm:ServerUrl" value="https://<id>.apm.<region>.cloud.es.io:443" />
  <add key="ElasticApm:ApiKey"    value="<base64 agent key>" />
  <!-- older APM Server setups use a secret token instead of an API key -->
  <!-- <add key="ElasticApm:SecretToken" value="<token>" /> -->
  <add key="ElasticApm:LogLevel"  value="Warning" />   <!-- raise to Debug only while troubleshooting -->
</appSettings>
```

To keep the key out of source control, leave `ElasticApm:ApiKey` out of `Web.config` and set it on the server instead:

- **IIS:** set `ELASTIC_APM_API_KEY` as an environment variable on the application pool (IIS Manager → Configuration Editor → `system.applicationHost/applicationPools` → your pool → `environmentVariables`).
- **Windows service:** add it to the service's `Environment` value in the registry.

If you use the Elastic **profiler** (the zero-code agent attached to the application pool), its own `COR_PROFILER*` variables stay on the pool as installed. The settings above work the same way with it.

The agent talks to Elastic over outbound HTTPS (443). If the servers reach the internet through a proxy, allow the APM host there.

**Check:** recycle the pool (or restart the service), then send a few requests. Within a minute, Kibana → **Observability → Applications → Service inventory** should list `Shipments-UI` and `Shipments-WCF`. If nothing shows up, set `ElasticApm:LogLevel` to `Debug` for a moment. Then check the profiler log folder `C:\ProgramData\elastic\apm-agent-dotnet\logs` for connection errors such as 401 (wrong key) or certificate failures.

Sampling rate, span limits and capture settings can be changed later without touching servers: Kibana → **Applications → Settings → Agent configuration**, per service and environment.

## 3. Log correlation: trace IDs in every log line

Kibana links a log line to a trace when the stored log document has the fields **`trace.id`** and **`transaction.id`**. Install the matching package in each **host** application (UI and WCF host):

| Logging library | Package | Gives you |
| --- | --- | --- |
| NLog 5+ | `Contoso.Observability.NLog` | `${ContosoApmTraceId}`, `${ContosoApmTransactionId}` |
| log4net 2.0.17+ | `Contoso.Observability.Log4Net` | `%apm_trace_id`, `%apm_transaction_id` |

Use these Contoso renderers rather than Elastic's `Elastic.Apm.NLog` ones. In our lab, under the IIS profiler, Elastic's renderers came out **empty**. The Contoso renderers are evaluated on the logging thread and were verified.

### NLog (recommended: JSON file, nothing to parse later)

```xml
<nlog xmlns="http://www.nlog-project.org/schemas/NLog.xsd"
      xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <extensions>
    <add assembly="Contoso.Observability.NLog" />
  </extensions>
  <targets>
    <target xsi:type="File" name="elasticJson"
            fileName="D:\Logs\Shipments\shipments-wcf.json"
            archiveAboveSize="52428800" maxArchiveFiles="10">
      <layout xsi:type="JsonLayout">
        <attribute name="@timestamp"          layout="${date:universalTime=true:format=o}" />
        <attribute name="log.level"           layout="${level:lowercase=true}" />
        <attribute name="log.logger"          layout="${logger}" />
        <attribute name="message"             layout="${message}" />
        <attribute name="trace.id"            layout="${ContosoApmTraceId}" />
        <attribute name="transaction.id"      layout="${ContosoApmTransactionId}" />
        <attribute name="service.name"        layout="Shipments-WCF" />
        <attribute name="service.environment" layout="production" />
        <attribute name="error.stack_trace"   layout="${exception:format=tostring}" />
      </layout>
    </target>
  </targets>
  <rules>
    <logger name="*" minlevel="Info" writeTo="elasticJson" />
  </rules>
</nlog>
```

- `<extensions>` is required. NLog 5 doesn't load extension assemblies automatically, and without it the IDs are blank.
- Keep `service.name` and `service.environment` identical to the agent's `ServiceName` and `Environment`. That is what lets the service page in Kibana show its logs.
- You can keep your existing text file target alongside this one. Add `trace.id=${ContosoApmTraceId}` to its layout if you want the ID visible to people reading the file too.

### log4net (text pattern)

Register the converters in the layout, then put the IDs in a fixed position in the pattern:

```xml
<layout type="log4net.Layout.PatternLayout">
  <converter>
    <name value="apm_trace_id" />
    <type value="Contoso.Observability.ApmTraceIdPatternConverter, Contoso.Observability.Log4Net" />
  </converter>
  <converter>
    <name value="apm_transaction_id" />
    <type value="Contoso.Observability.ApmTransactionIdPatternConverter, Contoso.Observability.Log4Net" />
  </converter>
  <conversionPattern value="%utcdate{yyyy-MM-ddTHH:mm:ss.fffZ} %level [%apm_trace_id|%apm_transaction_id] %logger - %message%newline%exception" />
</layout>
```

A text line needs parsing when it's shipped (step 4) so that `trace.id` becomes a real field.

## 4. Log collection with Elastic Agent

1. **Install Elastic Agent** on each IIS / WCF server: Kibana → **Fleet → Add agent**. Pick or create a policy (for example `shipments-windows`) and run the shown `elastic-agent.exe install …` command as Administrator. The **System** integration in the policy already collects host metrics and Windows event logs.
2. **Add the integration "Custom Logs (Filestream)"** to that policy:
   - **Paths:** `D:\Logs\Shipments\*.json` (NLog JSON) or your log4net file path.
   - **Dataset name:** `shipments` (data lands in `logs-shipments-<namespace>`).
3. Then pick the settings for your logging library:

   **NLog JSON.** Under **Parsers**, add:

   ```yaml
   - ndjson:
       target: ""
       overwrite_keys: true
       add_error_key: true
       expand_keys: true
   ```

   **log4net text.** Under **Parsers**, join exception stack traces onto their log line:

   ```yaml
   - multiline:
       type: pattern
       pattern: '^\d{4}-\d{2}-\d{2}T'
       negate: true
       match: after
   ```

   Under **Processors**, split out the fields:

   ```yaml
   - dissect:
       field: message
       tokenizer: '%{log_time} %{log.level} [%{trace.id}|%{transaction.id}] %{log.logger} - %{message_text}'
       target_prefix: ""
       ignore_failure: true
   - add_fields:
       target: service
       fields:
         name: Shipments-WCF
         environment: production
   ```

4. **Save and deploy** the policy. A new file is only picked up once it reaches **1024 bytes**, so a nearly empty test file can look like "nothing arrives".

## How to check correlation end to end

1. Send a request through the UI that calls the WCF service.
2. Kibana → **Applications → Shipments-WCF → Transactions**, then open one transaction.
3. Open the **Logs** tab of that transaction. You should see the log lines written during that request, matched on `trace.id`.
4. In **Discover** on `logs-shipments-*`, filter `trace.id : <id from the waterfall>` to see lines from both UI and WCF for the same user action.

| Symptom | Likely cause |
| --- | --- |
| `trace.id` empty in the file | `<extensions>` / converter not registered, or the line was logged outside a request (startup, timers) |
| IDs present in the file but the Logs tab is empty | The field wasn't parsed. Check in Discover that `trace.id` is a field, not just text inside `message` |
| Service logs tab empty, trace logs fine | `service.name` in the logs differs from the agent's `ServiceName` |
| Nothing arrives from the server | Agent not healthy in Fleet, wrong path, or file still under 1024 bytes |

## Verification status

- **Verified in our lab** (IIS, profiler agent 1.34.7, NLog 5):
  - service naming;
  - API-key connection;
  - Contoso NLog renderers producing `trace.id` / `transaction.id`;
  - an NLog file shipped by Elastic Agent.
- **Not yet lab-tested:** the log4net dissect/multiline settings above. Validate the pattern against a few real log lines before rollout.

Related: [Setup guide](customer-setup-guide.md) · [WCF + ASP.NET guide](wcf-aspnet-nuget-guide.md)
