using System;
using System.Collections.Concurrent;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using MethodBoundaryAspect.Fody.Attributes;

namespace Contoso.Observability
{
    /// <summary>
    /// Build-time woven aspect (MethodBoundaryAspect.Fody). Prefer assembly-level application
    /// with NamespaceFilter / TypeNameFilter / MethodNameFilter.
    /// </summary>
    [AttributeUsage(AttributeTargets.Method | AttributeTargets.Class | AttributeTargets.Assembly,
        AllowMultiple = true, Inherited = true)]
    public sealed class TraceAttribute : OnMethodBoundaryAspect
    {
        private static readonly ConcurrentDictionary<MethodBase, string> SpanNames =
            new ConcurrentDictionary<MethodBase, string>();

        /// <summary>
        /// When true, ElasticApmTraceBackend may start a root transaction if none exists
        /// (Windows services / workers). Default false — IIS profiler owns the root.
        /// </summary>
        public bool StartTransactions { get; set; }

        public override void OnEntry(MethodExecutionArgs args)
        {
            if (args.Method == null) return;
            if (!TraceSettings.Enabled) return;
            if (ShouldSkip(args.Method)) return;

            var name = SpanNames.GetOrAdd(args.Method, BuildSpanName);
            if (TraceSettings.IsExcluded(name)) return;

            // StartTransactions comes from this assembly's generated [assembly: Trace(...)],
            // so a worker library never changes behaviour for web libraries in the same process.
            var scope = TraceBackends.Current.StartSpanOrTransaction(name, "app", "business", StartTransactions);
            var declaring = args.Method.DeclaringType;
            if (declaring != null)
                TraceBackends.Current.SetLabel("code.namespace", declaring.FullName ?? declaring.Name);
            TraceBackends.Current.SetLabel("code.function", args.Method.Name);
            args.MethodExecutionTag = scope;
        }

        public override void OnExit(MethodExecutionArgs args)
        {
            var scope = args.MethodExecutionTag as IDisposable;
            if (scope == null) return;

            // Async: OnExit runs when the Task is returned; complete after await.
            if (args.ReturnValue is Task task)
            {
                if (!task.IsCompleted)
                    TraceBackends.Current.OnAsyncReturn(scope);
                TraceScope.CompleteAsync(scope, task, null);
                return;
            }

            scope.Dispose();
        }

        public override void OnException(MethodExecutionArgs args)
        {
            var scope = args.MethodExecutionTag as IDisposable;
            if (args.Exception != null && ExceptionCapture.TryMark(args.Exception))
            {
                TraceBackends.Current.CaptureException(args.Exception);
            }
            scope?.Dispose();
        }

        private static string BuildSpanName(MethodBase method)
        {
            var typeName = method.DeclaringType != null ? method.DeclaringType.Name : "Unknown";
            return typeName + "." + method.Name;
        }

        private static bool ShouldSkip(MethodBase method)
        {
            // Defense in depth if a compiler-generated method is still woven.
            if (method.Name == "MoveNext" || method.Name == "SetStateMachine") return true;
            var type = method.DeclaringType;
            if (type == null) return false;
            if (type.Name.IndexOf('>') >= 0) return true; // <>c, <Method>d__N
            if (type.IsDefined(typeof(CompilerGeneratedAttribute), false)) return true;
            if (method.IsDefined(typeof(CompilerGeneratedAttribute), false)) return true;
            return false;
        }
    }
}
