using System;
using System.Linq;
using System.Reflection;
using Sitecore.Data;
using Sitecore.Data.Items;
using Sitecore.Data.Managers;
using Sitecore.Data.Templates;
using Sitecore.Resources.Media;

namespace Spe.Core.Extensions
{
    public static class ItemExtensions
    {
        private const string AccessRightsPath = "/sitecore/system/Modules/PowerShell/Settings/Access";
        private const string ScriptLibraryPath = "/sitecore/system/Modules/PowerShell/Script Library";

        // Resource files came in Sitecore 10.1, the API that says which source holds an item in 10.3; we compile against 9.2
        private static readonly MethodInfo GetItemLocationsMethod =
            typeof(DataSource).GetMethod("GetItemLocations", new[] { typeof(ID) });
        private static readonly Type ItemLocationsExtensions = typeof(DataSource).Assembly.GetType(
            "Sitecore.Data.DataProviders.ItemLocations.AggregatedItemLocationsExtensions");
        private static readonly bool HasResourceFiles = typeof(DataSource).Assembly.GetType(
            "Sitecore.Data.DataProviders.CompositeDataProvider") != null;

        public static string GetItemSource(this Item item)
        {
            if (item == null) return null;
            if (GetItemLocationsMethod == null || ItemLocationsExtensions == null)
            {
                return HasResourceFiles ? "Unknown" : "Database";
            }

            var locations = GetItemLocationsMethod.Invoke(item.Database.DataManager.DataSource, new object[] { item.ID });
            bool Is(string check) => (bool)ItemLocationsExtensions.GetMethod(check).Invoke(null, new[] { locations });

            if (Is("IsOverridden")) return "Overridden";
            if (Is("IsResource")) return "Resource";
            if (Is("IsSql")) return "Database";
            return "Unknown";
        }

        public static bool InheritsFrom(this Item item, ID templateId)
        {
            return item != null && TemplateManager.GetTemplate(item) is Template template &&
                   template.InheritsFrom(templateId);
        }

        public static bool IsUnderPath(this Item item, string path)
        {
            if (item == null || path == null) return false;
            var itemPath = item.Paths.Path;
            return itemPath.Equals(path, StringComparison.OrdinalIgnoreCase)
                || itemPath.StartsWith(path + "/", StringComparison.OrdinalIgnoreCase);
        }

        public static bool IsUnderAccessRights(this Item item)
        {
            return item.IsUnderPath(AccessRightsPath);
        }

        public static bool IsUnderScriptLibrary(this Item item)
        {
            return item.IsUnderPath(ScriptLibraryPath);
        }

        public static bool IsPowerShellScript(this Item item)
        {
            return item.InheritsFrom(Templates.Script.Id);
        }

        public static bool IsPowerShellScriptTemplateField(this Item item)
        {
            return item.ID == Templates.Script.Fields.ScriptBody;
        }

        public static bool IsPowerShellModule(this Item item)
        {
            return item.InheritsFrom(Templates.ScriptModule.Id);
        }

        public static bool IsPowerShellModuleFolder(this Item item)
        {
            return item.InheritsFrom(Templates.ScriptModuleFolder.Id);
        }

        public static bool IsPowerShellLibrary(this Item item)
        {
            return item.InheritsFrom(Templates.ScriptLibrary.Id);
        }

        public static void Edit(this Item item, Action<ItemEditArgs> action)
        {
            var args = new ItemEditArgs() { Item = item };
            try
            {
                var wasEditing = item.Editing.IsEditing;
                if (!wasEditing)
                {
                    item.Editing.BeginEdit();
                }
                action(args);
                if (!wasEditing)
                {
                    if (args.Save)
                    {
                        item.Editing.EndEdit(args.UpdateStatistics, args.Silent);
                    }
                    else
                    {
                        item.Editing.CancelEdit();
                    }
                }
            }
            catch
            {
                if (args.SaveOnError)
                {
                    item.Editing.EndEdit(args.UpdateStatistics, args.Silent);
                }
                else
                {
                    item.Editing.CancelEdit();
                }
                throw;
            }
        }

        public class ItemEditArgs
        {
            /// <summary>
            ///     is set to true this instance will update statistics
            ///     default: true
            /// </summary>
            public bool UpdateStatistics { get; set; } = true;

            /// <summary>
            ///     if set to true this instance is silent
            ///     default: false
            /// </summary>
            public bool Silent { get; set; }

            /// <summary>
            ///     if set to true a succesful operation will result in item being saved
            ///     default: true
            /// </summary>
            public bool Save { get; set; } = true;

            /// <summary>
            ///     if set to true the edited item will get saved despite exceptions in clause code
            ///     default: false
            /// </summary>
            public bool SaveOnError { get; set; }

            /// <summary>
            ///     Edited Item
            ///     default: false
            /// </summary>
            public Item Item { get; set; }
        }

        public static bool IsVersioned(this Item item)
        {
            var mediaData = new MediaData(new MediaItem(item));
            var field = item.Fields[mediaData.DataFieldName];
            if (!field.Shared)
            {
                return !field.Unversioned;
            }

            return false;
        }
        
        public static Item FirstExistingVersion(this Item item)
        {
            if (item != null && item.Versions.Count == 0)
            {
                var allVersions = item.Versions.GetVersions(true);
                if (allVersions.Any())
                {
                    return allVersions.FirstOrDefault();
                }
            }

            return item;
        }
        
        public static Item GetAncestorOfTemplate(this Item item, ID templateId)
        {
            if (item == null)
                return (Item) null;
            Template template = TemplateManager.GetTemplate(templateId, item.Database);
            if (template == null)
                return (Item) null;
            ID id = item.ID;
            for (; item != null; item = item.Parent)
            {
                Template parentTemplate = TemplateManager.GetTemplate(item);
                if (parentTemplate != null && parentTemplate.DescendsFromOrEquals(template.ID))
                {
                    return item;
                }
            }
            return null;
        }
        
    }
}