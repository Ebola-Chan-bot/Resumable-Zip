@{
    RootModule = '断线续压.psm1'
    ModuleVersion = '1.1.0'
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
            ReleaseNotes = '新增按指定算法为 ZIP 输出校验哈希文件，默认使用 MD5，留空可关闭。'
        }
    }
}