using System.Web;

namespace Spe.Client.Applications.UploadFile
{
    internal static class UploadErrorMessage
    {
        // Message is a Literal that renders raw HTML, and the error text can carry the client's file name.
        internal static string Build(string template, string errorText)
        {
            return string.Format(template, HttpUtility.HtmlEncode(errorText));
        }
    }
}
