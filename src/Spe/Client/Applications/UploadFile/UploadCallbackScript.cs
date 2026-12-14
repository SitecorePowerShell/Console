using System.Web;

namespace Spe.Client.Applications.UploadFile
{
    internal static class UploadCallbackScript
    {
        // Sheer arguments cannot carry a double quote, so it is dropped; JS encoding guards the literal and </script>.
        internal static string Build(string method, string argument = null)
        {
            var command = argument == null
                ? method + "()"
                : method + "(\"" + argument.Replace("\"", string.Empty) + "\")";
            return "<html><head><script type=\"text/JavaScript\" language=\"javascript\">" +
                   "window.top.scForm.getTopModalDialog().frames[0].scForm.postRequest(\"\", \"\", \"\", " +
                   HttpUtility.JavaScriptStringEncode(command, true) +
                   ")</script></head><body>Done</body></html>";
        }
    }
}
