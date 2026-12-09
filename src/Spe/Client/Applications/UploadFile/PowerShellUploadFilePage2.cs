using System;
using System.Web;
using Sitecore;
using Sitecore.Configuration;
using Sitecore.Data;
using Sitecore.Data.Managers;
using Sitecore.Globalization;
using Sitecore.Pipelines;
using Sitecore.Pipelines.Upload;
using Sitecore.Shell.Web.UI;
using Sitecore.Web;
using Sitecore.Web.UI.XmlControls;
using Spe.Client.Applications.UploadFile.Validation;
using Spe.Core.Diagnostics;

namespace Spe.Client.Applications.UploadFile
{
    public class PowerShellUploadFilePage2 : SecurePage
    {
        protected override void OnInit(EventArgs e)
        {
            var control = ControlFactory.GetControl("PowerShellUploadFile");
            if (control != null)
                Controls.Add(control);
            base.OnInit(e);
        }

        protected override void OnLoad(EventArgs e)
        {
            base.OnLoad(e);
            if (MaxRequestLengthExceeded)
            {
                WriteCallback("ShowFileTooBig");
            }
            else
            {
                if (IsEvent)
                    return;
                if (Request.Files.Count <= 0)
                    return;
                try
                {
                    string[] patterns = Factory.GetStringSet("powershell/uploadFile/allowedFileTypes/pattern")?.ToArray() ?? new string[] { "image/*" };
                    var contentTypeValidator = new ContentTypeValidator(patterns);
                    var result = contentTypeValidator.Validate(Request.Files);
                    if (!result.Valid)
                    {
                        var failedValidationMessage = "The file type is not on the configured list of approved file types.";
                        CancelFailedValidation(failedValidationMessage);
                        PowerShellLog.Warn($"[Upload] action=validateContentType status=rejected detail=\"{result.Message}\"");
                        return;
                    }

                    var pathOrId = Sitecore.Context.ClientPage.ClientRequest.Form["ItemUri"];
                    var langStr = Sitecore.Context.ClientPage.ClientRequest.Form["LanguageName"];
                    var language = langStr.Length > 0
                        ? LanguageManager.GetLanguage(langStr) ?? Sitecore.Context.ContentLanguage
                        : Sitecore.Context.ContentLanguage;
                    var itemUri = ItemUri.Parse(pathOrId);
                    var uploadArgs = new UploadArgs();
                    if (itemUri != null)
                    {
                        pathOrId = itemUri.GetPathOrId();
                        uploadArgs.Destination = Settings.Media.UploadAsFiles
                            ? UploadDestination.File
                            : UploadDestination.Database;
                    }
                    else
                    {
                        uploadArgs.Destination = UploadDestination.File;
                        uploadArgs.FileOnly = true;
                        string[] allowedLocations = Factory.GetStringSet("powershell/uploadFile/allowedLocations/path").ToArray();
                        var validator = new UploadLocationValidator(allowedLocations);
                        pathOrId = validator.GetFullPath(pathOrId);
                        if (!validator.Validate(pathOrId))
                        {
                            var failedValidationMessage = "The upload folder is not on the list of allowed upload locations.";
                            CancelFailedValidation(failedValidationMessage);
                            PowerShellLog.Warn($"[Upload] action=validateLocation status=rejected path=\"{pathOrId}\"");
                            return;
                        }
                    }
                    uploadArgs.Files = Request.Files;
                    uploadArgs.Folder = pathOrId;
                    uploadArgs.Overwrite = Sitecore.Context.ClientPage.ClientRequest.Form["Overwrite"].Length > 0;
                    uploadArgs.Unpack = Sitecore.Context.ClientPage.ClientRequest.Form["Unpack"].Length > 0;
                    uploadArgs.Versioned = Sitecore.Context.ClientPage.ClientRequest.Form["Versioned"].Length > 0;
                    uploadArgs.Language = language;
                    uploadArgs.CloseDialogOnEnd = false;
                    PipelineFactory.GetPipeline("uiUpload").Start(uploadArgs);
                    string fileName;
                    if (uploadArgs.UploadedItems.Count > 0)
                    {
                        fileName = uploadArgs.UploadedItems[0].ID.ToString();
                        PowerShellLog.Audit("[Upload] action=uploadFile items=\"{0}\"", StringUtil.Join(uploadArgs.UploadedItems, ", ", "Name"));
                    }
                    else
                    {
                        var fileHandle = uploadArgs.Properties["filename"];
                        if (fileHandle != null)
                        {
                            fileName = WebUtil.UrlEncode(FileHandle.GetFilename(fileHandle.ToString()));
                        }
                        else if (uploadArgs.Unpack)
                        {
                            fileName = WebUtil.UrlEncode(uploadArgs.Folder);
                        }
                        else
                        {
                            fileName = string.Empty;
                        }
                    }
                    if (!string.IsNullOrEmpty(uploadArgs.ErrorText))
                        return;
                    WriteCallback("EndUploading", fileName);
                }
                catch (OutOfMemoryException)
                {
                    WriteCallback("ShowFileTooBig", Request.Files[0].FileName);
                }
                catch (Exception ex)
                {
                    while (ex.InnerException != null)
                    {
                        ex = ex.InnerException;
                    }
                    if (ex is OutOfMemoryException)
                        WriteCallback("ShowFileTooBig", Request.Files[0].FileName);
                    else
                        WriteCallback("ShowError", ex.Message);
                }
            }
        }

        private static void CancelFailedValidation(string errorText)
        {
            WriteCallback("ShowValidationError", Translate.Text(errorText));
        }

        private static void WriteCallback(string method, string argument = null)
        {
            HttpContext.Current.Response.Write(UploadCallbackScript.Build(method, argument));
        }

    }
}