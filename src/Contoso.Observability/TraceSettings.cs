using System;
#if !NETCOREAPP
using System.Configuration;
#endif
using System.Text.RegularExpressions;
using System.Threading;

namespace Contoso.Observability
{
    /// <summary>
    /// Runtime knobs, read once (lazy, thread-safe).
    /// Contoso:Trace:Enabled — kill switch (default true).
    /// Contoso:Trace:Exclude — regex over "Type.Method".
    /// Lookup order: appSettings (.NET Framework only), then environment variable
    /// (Contoso__Trace__Enabled), then runtimeconfig.json / AppContext data.
    /// </summary>
    public static class TraceSettings
    {
        public const string EnabledKey = "Contoso:Trace:Enabled";
        public const string ExcludeKey = "Contoso:Trace:Exclude";

        private static readonly Lazy<State> Cached = new Lazy<State>(Load, LazyThreadSafetyMode.ExecutionAndPublication);

        public static bool Enabled => Cached.Value.Enabled;

        public static bool IsExcluded(string typeDotMethod)
        {
            var exclude = Cached.Value.Exclude;
            if (exclude == null || string.IsNullOrEmpty(typeDotMethod)) return false;
            return exclude.IsMatch(typeDotMethod);
        }

        internal static string Read(string key)
        {
#if !NETCOREAPP
            try
            {
                var fromConfig = ConfigurationManager.AppSettings[key];
                if (!string.IsNullOrWhiteSpace(fromConfig)) return fromConfig;
            }
            catch
            {
            }
#endif
            try
            {
                // Same mapping Microsoft.Extensions.Configuration uses for "Section:Key".
                var fromEnv = Environment.GetEnvironmentVariable(key.Replace(":", "__"));
                if (!string.IsNullOrWhiteSpace(fromEnv)) return fromEnv;
            }
            catch
            {
            }

            try
            {
                var fromAppContext = AppDomain.CurrentDomain.GetData(key) as string;
                if (!string.IsNullOrWhiteSpace(fromAppContext)) return fromAppContext;
            }
            catch
            {
            }

            return null;
        }

        private static State Load()
        {
            var enabled = true;
            var raw = Read(EnabledKey);
            if (!string.IsNullOrWhiteSpace(raw))
            {
                if (string.Equals(raw, "false", StringComparison.OrdinalIgnoreCase) || raw == "0")
                    enabled = false;
                else if (string.Equals(raw, "true", StringComparison.OrdinalIgnoreCase) || raw == "1")
                    enabled = true;
            }

            Regex exclude = null;
            try
            {
                var pattern = Read(ExcludeKey);
                if (!string.IsNullOrWhiteSpace(pattern))
                    exclude = new Regex(pattern, RegexOptions.Compiled | RegexOptions.CultureInvariant);
            }
            catch
            {
                exclude = null;
            }

            return new State(enabled, exclude);
        }

        private sealed class State
        {
            public State(bool enabled, Regex exclude)
            {
                Enabled = enabled;
                Exclude = exclude;
            }

            public bool Enabled { get; }
            public Regex Exclude { get; }
        }
    }
}
