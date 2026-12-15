Set-StrictMode -Version 3.0

function Convert-续压文件系统路径 {
    param([string]$路径)

    $提供程序 = $null
    $驱动器 = $null
    $完整路径 = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($路径, [ref]$提供程序, [ref]$驱动器)
    if ($提供程序.Name -ne 'FileSystem') {
        throw "只支持文件系统路径：$路径"
    }
    return [System.IO.Path]::GetFullPath($完整路径)
}

function Get-续压异常类别 {
    param([System.Exception]$异常)

    while ($null -ne $异常) {
        if ($异常 -is [System.IO.InvalidDataException]) {
            return '数据无效'
        }
        if ($异常 -is [System.IO.IOException]) {
            return '输入输出'
        }
        $异常 = $异常.InnerException
    }
    return '其他'
}

function Wait-续压源操作 {
    param(
        [scriptblock]$操作,
        [string]$说明
    )

    $已提示 = $false
    $重试次数 = 1
    while ($true) {
        try {
            $结果 = & $操作
            if ($已提示) {
                Write-Verbose "源文件已恢复：$说明"
            }
            return $结果
        }
        catch {
            $异常类别 = Get-续压异常类别 -异常 $_.Exception
            if ($异常类别 -ne '输入输出') {
                throw
            }
            if (-not $已提示) {
                Write-Warning "源文件暂时不可用，正在等待恢复：$说明。$($_.Exception.Message)"
                $已提示 = $true
            }
            Write-Progress -Id 0 -Activity '正在生成 ZIP' -Status "等待源文件恢复：$说明"
            Write-Verbose $_.Exception.Message
            Start-Sleep -Seconds $重试次数
            $重试次数++
        }
    }
}

function Get-续压源清单 {
    param(
        [string[]]$源路径,
        [string]$目标路径
    )

    $清单 = [System.Collections.Generic.List[object]]::new()
    $条目名称 = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $待处理 = [System.Collections.Generic.Stack[object]]::new()
    foreach ($当前路径 in $源路径) {
        $根项 = Wait-续压源操作 -说明 $当前路径 -操作 {
            $属性 = [System.IO.File]::GetAttributes($当前路径)
            if (($属性 -band [System.IO.FileAttributes]::Directory) -ne 0) {
                return [System.IO.DirectoryInfo]::new($当前路径)
            }
            return [System.IO.FileInfo]::new($当前路径)
        }
        $根名称 = $根项.Name.TrimEnd([char[]]'\/').Replace(':', '')
        if ([string]::IsNullOrWhiteSpace($根名称)) {
            $根名称 = $根项.FullName.TrimEnd([char[]]'\/').Split([char[]]'\/')[-1].Replace(':', '')
        }
        if ([string]::IsNullOrWhiteSpace($根名称)) {
            throw "无法为源路径生成 ZIP 条目名称：$当前路径"
        }
        $待处理.Push([pscustomobject]@{ 文件 = $根项; 名称 = $根名称 })
    }

    while ($待处理.Count -gt 0) {
        $当前项 = $待处理.Pop()
        $源项 = $当前项.文件
        $元数据 = Wait-续压源操作 -说明 $源项.FullName -操作 {
            $属性 = [System.IO.File]::GetAttributes($源项.FullName)
            if (($属性 -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw [System.IO.InvalidDataException]::new("不跟随符号链接、联接或其他重解析点：$($源项.FullName)")
            }
            $源项.Refresh()
            $是目录 = ($属性 -band [System.IO.FileAttributes]::Directory) -ne 0
            $长度 = [long]0
            if (-not $是目录) {
                $长度 = ([System.IO.FileInfo]$源项).Length
            }
            [pscustomobject]@{ 是目录 = $是目录; 长度 = $长度; 修改时间 = $源项.LastWriteTimeUtc }
        }

        if ($元数据.是目录) {
            $目录前缀 = $源项.FullName.TrimEnd([char[]]'\/') + [System.IO.Path]::DirectorySeparatorChar
            if ($目标路径.StartsWith($目录前缀, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "目标 ZIP 不能放在待压缩目录内部：$目标路径"
            }
        }
        elseif ([string]::Equals($源项.FullName, $目标路径, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw '源文件和目标 ZIP 不能使用同一路径。'
        }

        $名称 = $当前项.名称.Replace('\', '/')
        if ($元数据.是目录) {
            $名称 += '/'
        }
        if (-not $条目名称.Add($名称.TrimEnd('/'))) {
            throw "ZIP 内出现重复名称，请调整输入路径：$名称"
        }
        $清单.Add([pscustomobject]@{
            路径 = $源项.FullName
            名称 = $名称
            是目录 = $元数据.是目录
            长度 = $元数据.长度
            修改时间 = $元数据.修改时间
        })

        if ($元数据.是目录) {
            $子项 = @(Wait-续压源操作 -说明 $源项.FullName -操作 {
                return ([System.IO.DirectoryInfo]$源项).GetFileSystemInfos()
            })
            foreach ($子文件 in $子项) {
                $待处理.Push([pscustomobject]@{ 文件 = $子文件; 名称 = $名称 + $子文件.Name })
            }
        }
    }
    return $清单.ToArray()
}

function Open-续压源文件 {
    param([System.Collections.IDictionary]$状态)

    $源流 = $null
    try {
        $源流 = [System.IO.FileStream]::new($状态.路径, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read, 65536, [System.IO.FileOptions]::SequentialScan)
        $源流.Position = $状态.偏移
        return $源流
    }
    catch {
        if ($null -ne $源流) {
            $源流.Dispose()
        }
        throw
    }
}

function New-续压哈希器 {
    param([string]$算法)

    switch ($算法) {
        'MD5' { return [System.Security.Cryptography.MD5]::Create() }
        'SHA1' { return [System.Security.Cryptography.SHA1]::Create() }
        'SHA256' { return [System.Security.Cryptography.SHA256]::Create() }
        'SHA384' { return [System.Security.Cryptography.SHA384]::Create() }
        'SHA512' { return [System.Security.Cryptography.SHA512]::Create() }
        default { throw "不支持哈希算法：$算法。支持：MD5、SHA1、SHA256、SHA384、SHA512。" }
    }
}

function Move-续压输出文件 {
    param(
        [string]$源路径,
        [string]$目标路径
    )

    if ([System.IO.File]::Exists($目标路径)) {
        [System.IO.File]::Replace($源路径, $目标路径, $null)
        return
    }
    try {
        [System.IO.File]::Move($源路径, $目标路径)
    }
    catch [System.IO.IOException] {
        if (-not [System.IO.File]::Exists($目标路径)) {
            throw
        }
        [System.IO.File]::Replace($源路径, $目标路径, $null)
    }
}

function Compress-可续传ZIP {
    <#
    .SYNOPSIS
    将文件或目录压缩为标准 ZIP，源文件暂时断开后从当前文件的已处理位置自动继续。
    .DESCRIPTION
    使用内置 ZipArchive 保留当前条目的压缩状态。只重试源文件的读取，目标写入失败会立即终止。源文件暂时不可用时无限重试，等待间隔从 1 秒起每次递增 1 秒。支持 ZIP64、空目录、隐藏文件和 Unicode 名称。目录以自身名称作为 ZIP 内的根目录。所有路径均按字面量解释，不展开通配符。
    续压要求本次 PowerShell 调用持续运行，目标盘保持在线，并且源文件以相同路径重新出现。进程退出后无法从临时文件恢复。重连时按原路径重新打开并定位到已处理偏移，不校验文件身份或内容。
    .PARAMETER 路径
    一个或多个文件、目录的字面量路径。
    .PARAMETER 目标ZIP
    尚不存在的目标文件路径。父目录必须已存在，且不能位于任一源目录内部。
    .PARAMETER 压缩级别
    最优、快速或不压缩。默认不压缩。
    .PARAMETER 缓冲区MB
    顺序读写的缓冲区大小，默认 4 MiB，不会将整个源文件读入内存。
    .PARAMETER 哈希算法
    为最终 ZIP 输出哈希文件，默认使用 MD5。支持 MD5、SHA1、SHA256、SHA384 和 SHA512；指定为空字符串时不输出哈希文件。哈希文件与 ZIP 位于同一目录，名称为目标 ZIP 加算法小写后缀。
    .EXAMPLE
    Compress-可续传ZIP -路径 'E:\资料\超大文件.bin' -目标ZIP 'D:\备份\超大文件.zip'
    .EXAMPLE
    Compress-可续传ZIP -路径 'E:\照片', 'E:\资料' -目标ZIP 'D:\备份\移动盘.zip' -压缩级别 快速 -Verbose
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string[]]$路径,

        [Parameter(Mandatory, Position = 1)]
        [ValidateNotNullOrEmpty()]
        [string]$目标ZIP,

        [ValidateSet('最优', '快速', '不压缩')]
        [string]$压缩级别 = '不压缩',

        [ValidateRange(1, 64)]
        [int]$缓冲区MB = 4,

        [string]$哈希算法 = 'MD5'
    )

    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    $目标路径 = Convert-续压文件系统路径 $目标ZIP
    if ([System.IO.File]::Exists($目标路径) -or [System.IO.Directory]::Exists($目标路径)) {
        throw "目标路径已经存在，不会覆盖：$目标路径"
    }
    if (-not [System.IO.Directory]::Exists([System.IO.Path]::GetDirectoryName($目标路径))) {
        throw "目标 ZIP 的父目录不存在：$目标路径"
    }
    $哈希算法名称 = $null
    if (-not [string]::IsNullOrWhiteSpace($哈希算法)) {
        $哈希算法名称 = $哈希算法.Trim().ToUpperInvariant().Replace('-', '')
    }
    $哈希路径 = $null
    if ($null -ne $哈希算法名称) {
        $哈希路径 = $目标路径 + '.' + $哈希算法名称.ToLowerInvariant()
        if ([System.IO.File]::Exists($哈希路径) -or [System.IO.Directory]::Exists($哈希路径)) {
            throw "哈希文件路径已经存在，不会覆盖：$哈希路径"
        }
    }
    $源路径 = @($路径 | ForEach-Object { Convert-续压文件系统路径 $_ })
    Write-Progress -Id 0 -Activity '正在生成 ZIP' -Status '正在收集源文件清单'
    $清单 = @(Get-续压源清单 -源路径 $源路径 -目标路径 $目标路径)
    $总字节数 = [long]0
    $文件数量 = 0
    foreach ($清单项 in $清单) {
        $总字节数 += $清单项.长度
        if (-not $清单项.是目录) {
            $文件数量++
        }
    }
    $级别 = [System.IO.Compression.CompressionLevel]::Optimal
    if ($压缩级别 -eq '快速') {
        $级别 = [System.IO.Compression.CompressionLevel]::Fastest
    }
    elseif ($压缩级别 -eq '不压缩') {
        $级别 = [System.IO.Compression.CompressionLevel]::NoCompression
    }

    $哈希器 = $null
    if ($null -ne $哈希算法名称) {
        $哈希器 = New-续压哈希器 -算法 $哈希算法名称
    }
    $临时路径 = $目标路径 + '.压缩中.' + [guid]::NewGuid().ToString('N')
    $输出流 = $null
    $哈希流 = $null
    $归档 = $null
    $源流 = $null
    $条目流 = $null
    $已提交字节 = [long]0
    $完成 = $false
    $哈希值 = $null
    $缓冲区 = [byte[]]::new($缓冲区MB * 1MB)
    $进度计时器 = [System.Diagnostics.Stopwatch]::StartNew()
    $总计时器 = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $输出流 = [System.IO.FileStream]::new($临时路径, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::Read, 1MB, [System.IO.FileOptions]::SequentialScan)
        $归档写入流 = $输出流
        if ($null -ne $哈希器) {
            $哈希流 = [System.Security.Cryptography.CryptoStream]::new($输出流, $哈希器, [System.Security.Cryptography.CryptoStreamMode]::Write, $true)
            $归档写入流 = $哈希流
        }
        $归档 = [System.IO.Compression.ZipArchive]::new($归档写入流, [System.IO.Compression.ZipArchiveMode]::Create, $true, [System.Text.Encoding]::UTF8)
        foreach ($清单项 in $清单) {
            $条目 = $归档.CreateEntry($清单项.名称, $级别)
            $时间 = $清单项.修改时间.ToLocalTime()
            if ($时间.Year -lt 1980) {
                $时间 = [datetime]::new(1980, 1, 1)
            }
            elseif ($时间.Year -gt 2107) {
                $时间 = [datetime]::new(2107, 12, 31, 23, 59, 58)
            }
            $条目.LastWriteTime = [System.DateTimeOffset]::new($时间)
            if ($清单项.是目录) {
                continue
            }
            $状态 = @{
                路径 = $清单项.路径
                长度 = $清单项.长度
                偏移 = [long]0
            }
            $条目流 = $条目.Open()
            while ($状态.偏移 -lt $状态.长度 -or $null -eq $源流) {
                $读取状态 = @{ 数量 = 0; 流 = $源流 }
                $源流 = Wait-续压源操作 -说明 "$($状态.路径)，已压缩 $($状态.偏移) 字节" -操作 {
                    $当前流 = $读取状态.流
                    try {
                        if ($null -eq $当前流) {
                            $当前流 = Open-续压源文件 -状态 $状态
                            $读取状态.流 = $当前流
                        }
                        $本次数量 = [int][Math]::Min([long]$缓冲区.Length, $状态.长度 - $状态.偏移)
                        $读取状态.数量 = $当前流.Read($缓冲区, 0, $本次数量)
                        if ($本次数量 -gt 0 -and $读取状态.数量 -eq 0) {
                            throw [System.IO.IOException]::new('源文件在预期长度之前中断。')
                        }
                        return $当前流
                    }
                    catch {
                        if ($null -ne $当前流) {
                            try { $当前流.Dispose() } catch { Write-Verbose $_.Exception.Message }
                        }
                        $读取状态.流 = $null
                        throw
                    }
                }

                $读取数 = $读取状态.数量
                if ($读取数 -eq 0) {
                    break
                }
                $条目流.Write($缓冲区, 0, $读取数)
                $状态.偏移 += $读取数
                $已提交字节 += $读取数
                if ($进度计时器.ElapsedMilliseconds -ge 250 -or $状态.偏移 -eq $状态.长度) {
                    $百分比 = 100
                    if ($总字节数 -gt 0) {
                        $百分比 = [int][Math]::Min(100, 100.0 * $已提交字节 / $总字节数)
                    }
                    Write-Progress -Id 0 -Activity '正在生成 ZIP' -Status $清单项.名称 -PercentComplete $百分比 -CurrentOperation "$($状态.偏移) / $($状态.长度) 字节；总计 $已提交字节 / $总字节数 字节"
                    $进度计时器.Restart()
                }
            }
            $源流.Dispose()
            $源流 = $null
            $条目流.Dispose()
            $条目流 = $null
        }
        $归档.Dispose()
        $归档 = $null
        if ($null -ne $哈希流) {
            $哈希流.FlushFinalBlock()
            $哈希值 = [System.BitConverter]::ToString($哈希器.Hash).Replace('-', '').ToLowerInvariant()
            $哈希流.Dispose()
            $哈希流 = $null
        }
        $输出流.Flush($true)
        $ZIP字节数 = $输出流.Length
        $输出流.Dispose()
        $输出流 = $null
        Move-续压输出文件 -源路径 $临时路径 -目标路径 $目标路径
        if ($null -ne $哈希路径) {
            [System.IO.File]::WriteAllText($哈希路径, $哈希值 + [System.Environment]::NewLine, [System.Text.Encoding]::ASCII)
        }
        $完成 = $true
        [pscustomobject]@{
            目标ZIP = $目标路径
            哈希算法 = $哈希算法名称
            哈希文件 = $哈希路径
            哈希值 = $哈希值
            文件数量 = $文件数量
            原始字节数 = $总字节数
            ZIP字节数 = $ZIP字节数
            耗时 = $总计时器.Elapsed
        }
    }
    finally {
        foreach ($待释放 in @($源流, $条目流, $归档, $哈希流, $哈希器, $输出流)) {
            if ($null -ne $待释放) {
                try { $待释放.Dispose() } catch { Write-Verbose $_.Exception.Message }
            }
        }
        Write-Progress -Id 0 -Activity '正在生成 ZIP' -Completed
        if (-not $完成 -and [System.IO.File]::Exists($临时路径)) {
            Write-Warning "任务未完成，临时文件保留于：$临时路径。它不是完成的归档，也不能在新进程中续压。"
        }
    }
}

Export-ModuleMember -Function Compress-可续传ZIP