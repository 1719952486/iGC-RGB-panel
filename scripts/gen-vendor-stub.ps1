<#
.SYNOPSIS
    从真实的 iGameAPI.Contracts.dll 反射生成一份 API 桩（stub）源码，供 CI 编译使用。

.DESCRIPTION
    七彩虹的 iGameAPI.Contracts.dll 是闭源厂商组件，不随本仓库分发；CI 上没有安装 iGC.Lite。
    本脚本把厂商程序集的公开 API 面（命名空间 / 类型 / 字段 / 方法签名 / 枚举值 / 嵌套类型）
    翻译成等价形状的 C# 源码，用于「编译期符号解析」。生成物不含任何厂商实现，
    所有成员被调用时都会抛 NotSupportedException。

    生成物是纯 C# 源码，属于本仓库自己的代码，可以安全入库。

.PARAMETER ContractsDll
    真实 iGameAPI.Contracts.dll 的路径。

.PARAMETER OutFile
    输出 .cs 文件路径。默认 tools\vendor-stub\iGameAPI.Contracts.Stub.cs
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ContractsDll,

    [string]$OutFile = ''
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ContractsDll)) { throw "找不到 $ContractsDll" }

$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrEmpty($OutFile)) {
    $OutFile = Join-Path $repoRoot 'tools\vendor-stub\iGameAPI.Contracts.Stub.cs'
}

$asmPath = (Resolve-Path -LiteralPath $ContractsDll).Path
$asm = [System.Reflection.Assembly]::LoadFrom($asmPath)
$asmName = $asm.GetName()

# ------------------------------------------------------------------ 类型名
$script:primitiveMap = @{
    'System.Void'    = 'void'
    'System.Boolean' = 'bool'
    'System.Byte'    = 'byte'
    'System.SByte'   = 'sbyte'
    'System.Int16'   = 'short'
    'System.UInt16'  = 'ushort'
    'System.Int32'   = 'int'
    'System.UInt32'  = 'uint'
    'System.Int64'   = 'long'
    'System.UInt64'  = 'ulong'
    'System.Single'  = 'float'
    'System.Double'  = 'double'
    'System.Decimal' = 'decimal'
    'System.Char'    = 'char'
    'System.String'  = 'string'
    'System.Object'  = 'object'
}

function ConvertTo-CsTypeName {
    param([System.Type]$Type)

    if ($null -eq $Type) { return 'object' }

    if ($Type.IsByRef) {
        return (ConvertTo-CsTypeName -Type $Type.GetElementType())
    }

    if ($Type.IsArray) {
        $rank = $Type.GetArrayRank()
        $inner = ConvertTo-CsTypeName -Type $Type.GetElementType()
        if ($rank -eq 1) { return ($inner + '[]') }
        return ($inner + '[' + (',' * ($rank - 1)) + ']')
    }

    if ($Type.IsGenericType) {
        $def = $Type.GetGenericTypeDefinition()
        $name = $def.FullName
        if ($null -eq $name) { $name = $def.Name }
        $tick = $name.IndexOf('`')
        if ($tick -ge 0) { $name = $name.Substring(0, $tick) }
        $name = $name.Replace('+', '.')
        $innerNames = @()
        foreach ($a in $Type.GetGenericArguments()) {
            $innerNames += (ConvertTo-CsTypeName -Type $a)
        }
        return ($name + '<' + ($innerNames -join ', ') + '>')
    }

    if ($Type.IsGenericParameter) { return $Type.Name }

    if ($null -ne $Type.FullName -and $script:primitiveMap.ContainsKey($Type.FullName)) {
        return $script:primitiveMap[$Type.FullName]
    }

    if ($null -eq $Type.FullName) { return $Type.Name }

    return $Type.FullName.Replace('+', '.')
}

function ConvertTo-ParamList {
    param([System.Reflection.ParameterInfo[]]$Parameters)

    $parts = @()
    foreach ($p in $Parameters) {
        $mod = ''
        if ($p.IsOut) { $mod = 'out ' }
        elseif ($p.ParameterType.IsByRef) { $mod = 'ref ' }
        else {
            foreach ($attr in $p.GetCustomAttributes($false)) {
                if ($attr.GetType().FullName -eq 'System.ParamArrayAttribute') { $mod = 'params ' }
            }
        }
        $parts += ($mod + (ConvertTo-CsTypeName -Type $p.ParameterType) + ' ' + $p.Name)
    }
    return ($parts -join ', ')
}

# ------------------------------------------------------------------ 输出
$script:sb = New-Object System.Text.StringBuilder
function Add-Line {
    param([string]$Text = '')
    [void]$script:sb.AppendLine($Text)
}

$bindingAll = [System.Reflection.BindingFlags]::Public -bor
              [System.Reflection.BindingFlags]::Static -bor
              [System.Reflection.BindingFlags]::Instance -bor
              [System.Reflection.BindingFlags]::DeclaredOnly

$script:typeCount = 0

function Write-Type {
    param(
        [System.Type]$Type,
        [int]$Depth
    )

    $script:typeCount++
    $pad = '    ' * $Depth

    $kind = 'class'
    if ($Type.IsEnum) { $kind = 'enum' }
    elseif ($Type.IsInterface) { $kind = 'interface' }
    elseif ($Type.IsValueType -and -not $Type.IsEnum) { $kind = 'struct' }
    elseif ($Type.IsAbstract -and $Type.IsSealed) { $kind = 'static class' }
    elseif ($Type.IsAbstract) { $kind = 'abstract class' }
    elseif ($Type.IsSealed) { $kind = 'sealed class' }

    # 委托
    if ($Type.BaseType -ne $null -and $Type.BaseType.FullName -eq 'System.MulticastDelegate') {
        $invoke = $Type.GetMethod('Invoke')
        $ret = ConvertTo-CsTypeName -Type $invoke.ReturnType
        $plist = ConvertTo-ParamList -Parameters $invoke.GetParameters()
        Add-Line ($pad + 'public delegate ' + $ret + ' ' + $Type.Name + '(' + $plist + ');')
        Add-Line ''
        return
    }

    $inherits = @()
    if (-not $Type.IsEnum -and -not $Type.IsInterface -and -not $Type.IsValueType) {
        if ($null -ne $Type.BaseType -and $Type.BaseType -ne [System.Object] -and $Type.BaseType.FullName -ne 'System.MulticastDelegate') {
            $inherits += (ConvertTo-CsTypeName -Type $Type.BaseType)
        }
    }
    foreach ($i in $Type.GetInterfaces()) {
        $inherits += (ConvertTo-CsTypeName -Type $i)
    }

    $suffix = ''
    if ($Type.IsEnum) {
        $underlying = ConvertTo-CsTypeName -Type ([System.Enum]::GetUnderlyingType($Type))
        if ($underlying -ne 'int') { $suffix = ' : ' + $underlying }
    }
    elseif ($inherits.Count -gt 0) {
        $suffix = ' : ' + ($inherits -join ', ')
    }

    Add-Line ($pad + 'public ' + $kind + ' ' + $Type.Name + $suffix)
    Add-Line ($pad + '{')

    $inner = $pad + '    '

    if ($Type.IsEnum) {
        $names = [System.Enum]::GetNames($Type)
        $values = [System.Enum]::GetValues($Type)
        for ($i = 0; $i -lt $names.Count; $i++) {
            $raw = [System.Convert]::ToInt64($values.GetValue($i))
            Add-Line ($inner + $names[$i] + ' = ' + $raw + ',')
        }
    }
    else {
        # 字段
        foreach ($f in ($Type.GetFields($bindingAll) | Sort-Object Name)) {
            $fm = 'public'
            $fval = ''
            if ($f.IsLiteral) {
                $fm += ' const'
                $raw = $f.GetRawConstantValue()
                if ($null -eq $raw) { $fval = ' = default' }
                elseif ($raw -is [string]) { $fval = ' = "' + $raw.Replace('\', '\\').Replace('"', '\"') + '"' }
                elseif ($raw -is [bool]) { if ($raw) { $fval = ' = true' } else { $fval = ' = false' } }
                elseif ($raw -is [char]) { $fval = " = '" + $raw + "'" }
                elseif ($f.FieldType.IsEnum) { $fval = ' = (' + (ConvertTo-CsTypeName -Type $f.FieldType) + ')' + [System.Convert]::ToInt64($raw) }
                else { $fval = ' = ' + [System.Convert]::ToString($raw, [System.Globalization.CultureInfo]::InvariantCulture) }
            }
            elseif ($f.IsStatic -and $f.IsInitOnly) { $fm += ' static readonly' }
            elseif ($f.IsStatic) { $fm += ' static' }
            Add-Line ($inner + $fm + ' ' + (ConvertTo-CsTypeName -Type $f.FieldType) + ' ' + $f.Name + $fval + ';')
        }

        # 构造函数
        if (-not $Type.IsInterface -and -not $Type.IsAbstract) {
            $isStruct = $Type.IsValueType -and -not $Type.IsEnum
            $structFields = @()
            if ($isStruct) {
                $structFields = $Type.GetFields($bindingAll)
            }
            foreach ($c in $Type.GetConstructors([System.Reflection.BindingFlags]::Public -bor [System.Reflection.BindingFlags]::Instance)) {
                $cpars = $c.GetParameters()
                # struct 的隐式无参构造不能手写，跳过
                if ($isStruct -and $cpars.Count -eq 0) { continue }
                $plist = ConvertTo-ParamList -Parameters $cpars
                Add-Line ($inner + 'public ' + $Type.Name + '(' + $plist + ')')
                Add-Line ($inner + '{')
                if ($isStruct) {
                    # struct 构造函数必须先完整赋值所有字段
                    foreach ($sf in $structFields) {
                        Add-Line ($inner + '    this.' + $sf.Name + ' = default(' + (ConvertTo-CsTypeName -Type $sf.FieldType) + ');')
                    }
                }
                Add-Line ($inner + '}')
            }
        }

        # 方法
        foreach ($m in ($Type.GetMethods($bindingAll) | Sort-Object Name)) {
            if ($m.IsSpecialName) { continue }
            if ($m.IsGenericMethodDefinition) { continue }
            if ($m.DeclaringType -ne $Type) { continue }

            $ret = ConvertTo-CsTypeName -Type $m.ReturnType
            $plist = ConvertTo-ParamList -Parameters $m.GetParameters()

            if ($Type.IsInterface) {
                Add-Line ($inner + $ret + ' ' + $m.Name + '(' + $plist + ');')
                continue
            }
            if ($Type.IsAbstract -and $m.IsAbstract) {
                Add-Line ($inner + 'public abstract ' + $ret + ' ' + $m.Name + '(' + $plist + ');')
                continue
            }

            $mm = 'public'
            if ($m.IsStatic) { $mm += ' static' }
            Add-Line ($inner + $mm + ' ' + $ret + ' ' + $m.Name + '(' + $plist + ')')
            Add-Line ($inner + '{')
            Add-Line ($inner + '    throw new global::System.NotSupportedException("CI 编译桩：这不是七彩虹的真实实现，请在装有 iGC.Lite 的机器上使用原始 DLL。");')
            Add-Line ($inner + '}')
        }

        # 嵌套类型（委托、内部结构等）
        foreach ($n in ($Type.GetNestedTypes([System.Reflection.BindingFlags]::Public) | Sort-Object Name)) {
            Write-Type -Type $n -Depth ($Depth + 1)
        }
    }

    Add-Line ($pad + '}')
    Add-Line ''
}

Add-Line '// <auto-generated>'
Add-Line '//   由 scripts/gen-vendor-stub.ps1 从真实的 iGameAPI.Contracts.dll 反射生成。'
Add-Line '//   用途：让 CI 在没有安装 iGC.Lite 的环境下完成编译。'
Add-Line '//   本文件只包含公开 API 的「形状」，没有任何厂商实现；任何成员被调用都会抛异常。'
Add-Line '//   正式运行时请使用七彩虹随 iGame Center / iGC.Lite 分发的原始 DLL。'
Add-Line '// </auto-generated>'
Add-Line '// ReSharper disable All'
Add-Line '#pragma warning disable 0067, 0108, 0114, 0169, 0649, 0618'
Add-Line ''
Add-Line ('// 源程序集：' + $asmName.FullName)
Add-Line ''

$byNamespace = @{}
foreach ($t in $asm.GetTypes()) {
    if (-not $t.IsPublic) { continue }
    if ($t.IsNested) { continue }
    if ($null -eq $t.Namespace) { continue }
    if (-not $byNamespace.ContainsKey($t.Namespace)) {
        $byNamespace[$t.Namespace] = New-Object System.Collections.ArrayList
    }
    [void]$byNamespace[$t.Namespace].Add($t)
}

foreach ($ns in ($byNamespace.Keys | Sort-Object)) {
    Add-Line ('namespace ' + $ns)
    Add-Line '{'
    foreach ($t in ($byNamespace[$ns] | Sort-Object Name)) {
        Write-Type -Type $t -Depth 1
    }
    Add-Line '}'
    Add-Line ''
}

$dir = Split-Path -Parent $OutFile
if (-not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}
$utf8 = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($OutFile, $script:sb.ToString(), $utf8)

Write-Host ('已生成：' + $OutFile) -ForegroundColor Green
Write-Host ('共 ' + $script:typeCount + ' 个类型，' + $byNamespace.Keys.Count + ' 个命名空间') -ForegroundColor Green
