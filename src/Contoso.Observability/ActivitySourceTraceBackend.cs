using System;
using System.Diagnostics;

namespace Contoso.Observability
{
    /// <summary>EDOT / OpenTelemetry-friendly backend using ActivitySource.</summary>
    public sealed class ActivitySourceTraceBackend : ITraceBackend
    {
        private static readonly ActivitySource Source = new ActivitySource("Contoso.Observability");

        public IDisposable StartSpanOrTransaction(string name, string type, string subtype, bool allowRootTransaction)
        {
            // Without a parent, an Internal activity would become a root span; only allow that
            // for assemblies that opted in (services / workers).
            if (Activity.Current == null && !allowRootTransaction) return Noop.Instance;

            var kind = Activity.Current == null ? ActivityKind.Server : ActivityKind.Internal;
            var activity = Source.StartActivity(name, kind);
            if (activity != null)
            {
                activity.SetTag("span.type", type);
                activity.SetTag("span.subtype", subtype);
            }
            return activity ?? (IDisposable)Noop.Instance;
        }

        public void CaptureException(Exception exception)
        {
            RecordException(Activity.Current, exception);
        }

        public void SetLabel(string key, string value)
        {
            if (Activity.Current == null || string.IsNullOrEmpty(key) || value == null) return;
            Activity.Current.SetTag(key, value);
        }

        public void OnAsyncReturn(IDisposable scope)
        {
            // The woven stub of an async method runs in the caller's execution context, so
            // StartActivity made the async span "current" for the caller too. Restore the parent
            // here; the async state machine already captured its own context with the child.
            var activity = scope as Activity;
            if (activity != null && Activity.Current == activity)
                Activity.Current = activity.Parent;
        }

        /// <summary>OpenTelemetry-style exception event plus Error status.</summary>
        internal static void RecordException(Activity activity, Exception exception)
        {
            if (activity == null || exception == null) return;
            activity.SetStatus(ActivityStatusCode.Error, exception.Message);
            activity.AddEvent(new ActivityEvent(
                "exception",
                tags: new ActivityTagsCollection
                {
                    { "exception.type", exception.GetType().FullName },
                    { "exception.message", exception.Message },
                    { "exception.stacktrace", exception.ToString() }
                }));
        }

        private sealed class Noop : IDisposable
        {
            public static readonly Noop Instance = new Noop();
            public void Dispose() { }
        }
    }
}
