using System.Collections.Generic;
using System.Text.RegularExpressions;

namespace Spe.Core.Diagnostics
{
    /// <summary>
    /// Splits a "[Category] key=value key=&quot;quoted value&quot;" log message into fields for the JSON log format.
    /// Kept free of Sitecore types so unit tests can call it directly.
    /// </summary>
    internal static class LogFieldParser
    {
        private static readonly Regex CategoryPattern = new Regex(@"^\[([^\]]+)\]\s*(.*)$", RegexOptions.Compiled);
        // A quoted value must close before whitespace or the end, so an injected leading quote cannot swallow later fields.
        private static readonly Regex KeyValuePattern = new Regex(@"(\w+)=(?:""(?<quoted>[^""]*)""(?=\s|$)|(?<plain>\S+))", RegexOptions.Compiled);

        public static Dictionary<string, object> Parse(string message)
        {
            var json = new Dictionary<string, object>();
            var categoryMatch = CategoryPattern.Match(message);

            if (!categoryMatch.Success)
            {
                json["message"] = message;
                return json;
            }

            json["type"] = categoryMatch.Groups[1].Value;
            foreach (Match kv in KeyValuePattern.Matches(categoryMatch.Groups[2].Value))
            {
                var key = kv.Groups[1].Value;
                // First occurrence wins so an injected key=value cannot overwrite a real field (#1444).
                if (!json.ContainsKey(key))
                {
                    json[key] = kv.Groups["quoted"].Success ? kv.Groups["quoted"].Value : kv.Groups["plain"].Value;
                }
            }

            return json;
        }
    }
}
