using System;

namespace Contoso.Observability
{
    /// <summary>Capture an exception at most once as it bubbles through nested woven frames.</summary>
    public static class ExceptionCapture
    {
        private const string CapturedKey = "contoso.apm.captured";

        /// <summary>True the first time an exception object is seen; false if already captured.</summary>
        public static bool TryMark(Exception exception)
        {
            if (exception == null) return false;
            try
            {
                if (exception.Data == null) return true;
                if (exception.Data.Contains(CapturedKey)) return false;
                exception.Data[CapturedKey] = true;
                return true;
            }
            catch
            {
                // Some exceptions reject Data mutations; still allow one capture attempt.
                return true;
            }
        }
    }
}
