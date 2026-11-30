using System;

namespace Contoso.Observability
{
    /// <summary>Thin backend so the Fody aspect can target Elastic APM or ActivitySource/EDOT.</summary>
    public interface ITraceBackend
    {
        /// <param name="allowRootTransaction">
        /// True only for assemblies woven with StartTransactions=true (services / workers).
        /// Decided per woven assembly, never process-wide.
        /// </param>
        IDisposable StartSpanOrTransaction(string name, string type, string subtype, bool allowRootTransaction);
        void CaptureException(Exception exception);
        void SetLabel(string key, string value);

        /// <summary>
        /// Called in the caller's context when a woven method returns a not-yet-completed Task.
        /// Backends that can, restore the caller's current span so later sibling calls are not
        /// parented to the still-running async span.
        /// </summary>
        void OnAsyncReturn(IDisposable scope);
    }

    public static class TraceBackends
    {
        /// <summary>
        /// Default backend. When OTEL exporter / auto-instrumentation env is present,
        /// use ActivitySource so zero-code EDOT can pick up Contoso.Observability spans
        /// via OTEL_DOTNET_AUTO_TRACES_ADDITIONAL_SOURCES — no Global.asax SDK required.
        /// </summary>
        public static ITraceBackend Current { get; set; } = CreateDefault();

        public static ITraceBackend CreateDefault()
        {
            if (IsOtelenabled())
                return new ActivitySourceTraceBackend();
            return new ElasticApmTraceBackend();
        }

        public static bool IsOtelenabled()
        {
            return !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("OTEL_EXPORTER_OTLP_ENDPOINT"))
                || !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("OTEL_DOTNET_AUTO_HOME"));
        }
    }
}
