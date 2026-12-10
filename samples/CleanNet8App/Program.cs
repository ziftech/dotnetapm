using System.Collections.Concurrent;
using System.Diagnostics;
using Contoso.Observability;

namespace CleanNet8App;

// Verification harness only; CleanService carries no tracing code.
internal static class Program
{
    private const string HostSourceName = "CleanNet8App.Host";
    private static readonly ActivitySource Host = new ActivitySource(HostSourceName);

    private static async Task<int> Main(string[] args)
    {
        var mode = args.Length > 0 ? args[0] : "activity";
        return mode switch
        {
            "activity" => await VerifyActivities(expectSpans: true),
            "activity-disabled" => await VerifyActivities(expectSpans: false),
            "elastic" => await SendToElastic(),
            _ => 2
        };
    }

    private static async Task<int> VerifyActivities(bool expectSpans)
    {
        var stopped = new ConcurrentBag<Activity>();
        using var listener = new ActivityListener
        {
            ShouldListenTo = s => s.Name == "Contoso.Observability" || s.Name == HostSourceName,
            Sample = (ref ActivityCreationOptions<ActivityContext> _) => ActivitySamplingResult.AllDataAndRecorded,
            ActivityStopped = a => { if (a.Source.Name == "Contoso.Observability") stopped.Add(a); }
        };
        ActivitySource.AddActivityListener(listener);
        TraceBackends.Current = new ActivitySourceTraceBackend();

        using (Host.StartActivity("request", ActivityKind.Server))
        {
            await Exercise();
        }

        var names = stopped.Select(a => a.DisplayName).OrderBy(n => n).ToArray();
        Console.WriteLine("NET8_SPANS=" + string.Join(",", names));

        if (!expectSpans)
        {
            if (names.Length != 0) { Console.WriteLine("NET8_FAIL kill switch ignored"); return 1; }
            Console.WriteLine("NET8_DISABLED_OK");
            return 0;
        }

        var expected = new[] { "CleanService.Boom", "CleanService.Ping", "CleanService.PingAsync" };
        if (!names.SequenceEqual(expected)) { Console.WriteLine("NET8_FAIL expected " + string.Join(",", expected)); return 1; }
        var boom = stopped.Single(a => a.DisplayName == "CleanService.Boom");
        if (boom.Status != ActivityStatusCode.Error) { Console.WriteLine("NET8_FAIL Boom not marked as error"); return 1; }
        Console.WriteLine("NET8_OK");
        return 0;
    }

    private static async Task<int> SendToElastic()
    {
        string traceId = null;
        await ApmEntryPoint.RunAsync("CleanNet8App.Verify", async () =>
        {
            traceId = Elastic.Apm.Agent.Tracer.CurrentTransaction?.TraceId;
            await Exercise();
        });
        Console.WriteLine("NET8_TRACE_ID=" + traceId);
        await Task.Delay(TimeSpan.FromSeconds(15));
        return string.IsNullOrEmpty(traceId) ? 1 : 0;
    }

    private static async Task Exercise()
    {
        var svc = new CleanService();
        svc.Ping("a");
        await svc.PingAsync("b");
        try { svc.Boom(); } catch (InvalidOperationException) { }
        _ = svc.Value;
    }
}
