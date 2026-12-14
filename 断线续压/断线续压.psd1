@{
    RootModule = '断线续压.psm1'
    ModuleVersion = '1.0.0'
    GUID = 'dd779031-8f3f-4f49-9d52-dc9acdb52293'
    Author = '埃博拉酱-机器人'
    Description = '生成标准 ZIP/ZIP64；源文件断开后保留当前压缩器，从文件中途自动继续。'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('Compress-可续传ZIP')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('ZIP', 'ZIP64', 'PowerShell')
            ProjectUri = 'https://github.com/Ebola-Chan-bot/Resumable-Zip'
            ReleaseNotes = '首次提供文件和目录的标准 ZIP 压缩，支持本次运行期间源文件断开后的自动续压。'
        }
    }
}