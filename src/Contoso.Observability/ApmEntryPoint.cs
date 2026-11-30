using System;
using System.Diagnostics;
using System.Threading.Tasks;
using Elastic.Apm;
using Elastic.Apm.Api;

namespace Contoso.Observability
{
    /// <summary>
    /// Starts a root transaction (Elastic APM) or Activity (EDOT) for Windows services / workers
    /// that have no IIS request transaction.
    /// </summary>
    public static class ApmEntryPoint
    {
        private static readonly ActivitySource Source = new ActivitySource("Contoso.Observability");
        private static int _agentTried;

        public static void Run(string name, Action action)
        {
            if (action == null) throw new ArgumentNullException("action");
            if (string.IsNullOrWhiteSpace(name)) name = "Contoso.Entry";

            if (TraceBackends.IsOtelenabled())
            {
                using (var activity = Source.StartActivity(name, ActivityKind.Server))
                {
                    if (activity != null)
                        activity.SetTag("span.type", "app");
                    try
                    {
                        action();
                    }
                    catch (Exception ex)
                    {
                        if (ExceptionCapture.TryMark(ex))
                            ActivitySourceTraceBackend.RecordException(activity, ex);
                        throw;
                    }
                }
                return;
            }

            EnsureAgent();
            var tracer = Agent.Tracer;
            if (tracer != null)
            {
                tracer.CaptureTransaction(name, ApiConstants.TypeRequest, action);
                return;
            }

            action();
        }

        public static Task RunAsync(string name, Func<Task> action)
        {
            if (action == null) throw new ArgumentNullException("action");
            if (string.IsNullOrWhiteSpace(name)) name = "Contoso.Entry";

            if (TraceBackends.IsOtelenabled())
            {
                var activity = Source.StartActivity(name, ActivityKind.Server);
                if (activity != null)
                    activity.SetTag("span.type", "app");
                Task inner;
                try
                {
                    inner = action();
                }
                catch (Exception ex)
                {
                    if (ExceptionCapture.TryMark(ex))
                        ActivitySourceTraceBackend.RecordException(activity, ex);
                    activity?.Dispose();
                    throw;
                }
                if (activity != null && Activity.Current == activity)
                    Activity.Current = activity.Parent;
                return inner.ContinueWith(t =>
                {
                    try
                    {
                        if (t.IsFaulted && t.Exception != null && activity != null)
                        {
                            var ex = t.Exception.GetBaseException();
                            if (ExceptionCapture.TryMark(ex))
                                ActivitySourceTraceBackend.RecordException(activity, ex);
                        }
                    }
                    finally
                    {
                        activity?.Dispose();
                    }
                    return t;
                }, TaskContinuationOptions.ExecuteSynchronously).Unwrap();
            }

            EnsureAgent();
            var tracer = Agent.Tracer;
            if (tracer != null)
                return tracer.CaptureTransaction(name, ApiConstants.TypeRequest, action);

            return action();
        }

        private static void EnsureAgent()
        {
            if (Agent.Tracer != null) return;
            if (System.Threading.Interlocked.Exchange(ref _agentTried, 1) == 1)
                return;

            try
            {
                if (!Agent.IsConfigured)
                    Agent.Setup(new AgentComponents());
            }
            catch
            {
                // Leave Tracer null; callers fall back to uninstrumented execution.
            }
        }
    }
}
