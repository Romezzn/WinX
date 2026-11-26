# =====================================================================
#  WinX - Editor completo de directivas de grupo
#  * Lee TODAS las plantillas administrativas (ADMX/ADML) de
#    %SystemRoot%\PolicyDefinitions, las mismas que usa gpedit.msc.
#  * Escribe en la GPO local (Registry.pol) Y en el registro en vivo, así el
#    cambio es inmediato y además aparece en gpedit.msc.
#  * Funciona también en Windows Home (sin gpedit).
# =====================================================================

$Global:WXPolDir = Join-Path $env:SystemRoot 'System32\GroupPolicy'
$Global:WXRegistryCse = '{35378EAC-683F-11D2-A89A-00C04FBBCFA2}'

# ---------------------------------------------------------------------
#  Utilidades XML (independientes de espacios de nombres y del adaptador de PowerShell)
# ---------------------------------------------------------------------
function Get-WXXmlChild($Node, [string]$Name) {
    if (-not $Node) { return $null }
    foreach ($c in $Node.ChildNodes) { if ($c.NodeType -eq 'Element' -and $c.LocalName -eq $Name) { return $c } }
    $null
}
function Get-WXXmlChildren($Node, [string]$Name) {
    if (-not $Node) { return @() }
    @(foreach ($c in $Node.ChildNodes) { if ($c.NodeType -eq 'Element' -and (-not $Name -or $c.LocalName -eq $Name)) { $c } })
}
function Get-WXXmlAttr($Node, [string]$Name) {
    if ($Node -and $Node.HasAttribute($Name)) { return $Node.GetAttribute($Name) }
    $null
}

function ConvertFrom-WXAdmxValue($Node) {
    # <enabledValue><decimal value="1"/></enabledValue>  ->  @{ Type; Value }
    if (-not $Node) { return $null }
    $c = @(Get-WXXmlChildren $Node)[0]
    if (-not $c) { return $null }
    switch ($c.LocalName) {
        'decimal'     { @{ Type = 'DWord'; Value = [uint32](Get-WXXmlAttr $c 'value') } }
        'longDecimal' { @{ Type = 'QWord'; Value = [uint64](Get-WXXmlAttr $c 'value') } }
        'string'      { @{ Type = 'String'; Value = $c.InnerText } }
        'delete'      { @{ Type = 'Delete'; Value = $null } }
        default       { $null }
    }
}

function ConvertFrom-WXAdmxList($Node, [string]$PolicyKey) {
    if (-not $Node) { return @() }
    $defKey = Get-WXXmlAttr $Node 'defaultKey'
    @(foreach ($it in Get-WXXmlChildren $Node 'item') {
        $k = Get-WXXmlAttr $it 'key'
        if (-not $k) { $k = if ($defKey) { $defKey } else { $PolicyKey } }
        [pscustomobject]@{ Key = $k; ValueName = (Get-WXXmlAttr $it 'valueName'); Value = (ConvertFrom-WXAdmxValue (Get-WXXmlChild $it 'value')) }
    })
}

# ---------------------------------------------------------------------
#  Catálogo ADMX
# ---------------------------------------------------------------------
function Get-WXAdmxCatalog {
    param([string]$Root = (Join-Path $env:SystemRoot 'PolicyDefinitions'))
    $langs = @((Get-UICulture).Name, (Get-Culture).Name, 'es-ES', 'en-US') | Select-Object -Unique
    $categories = @{}
    $supported = @{}
    $policies = New-Object System.Collections.ArrayList
    $files = @(Get-ChildItem -LiteralPath $Root -Filter '*.admx' -ErrorAction SilentlyContinue)
    Write-WXLog "Leyendo $($files.Count) plantillas administrativas de $Root ..."

    foreach ($f in $files) {
        try { $x = New-Object System.Xml.XmlDocument; $x.Load($f.FullName) } catch { continue }
        $pd = $x.DocumentElement
        # Textos del idioma
        $strings = @{}; $pres = @{}
        foreach ($l in $langs) {
            $admlPath = Join-Path $Root "$l\$($f.BaseName).adml"
            if (-not (Test-Path -LiteralPath $admlPath)) { continue }
            try {
                $a = New-Object System.Xml.XmlDocument; $a.Load($admlPath)
                $res = Get-WXXmlChild $a.DocumentElement 'resources'
                foreach ($s in Get-WXXmlChildren (Get-WXXmlChild $res 'stringTable') 'string') { $strings[$s.GetAttribute('id')] = $s.InnerText }
                foreach ($p in Get-WXXmlChildren (Get-WXXmlChild $res 'presentationTable') 'presentation') { $pres[$p.GetAttribute('id')] = $p }
            } catch {}
            break
        }
        $str = { param($v) if ($v -and $v -match '^\$\(string\.(.+)\)$') { $t = $strings[$Matches[1]]; if ($t) { $t } else { $Matches[1] } } else { $v } }

        # Espacios de nombres
        $nsNode = Get-WXXmlChild $pd 'policyNamespaces'
        $target = Get-WXXmlChild $nsNode 'target'
        $targetNs = Get-WXXmlAttr $target 'namespace'
        $prefixes = @{ (Get-WXXmlAttr $target 'prefix') = $targetNs }
        foreach ($u in Get-WXXmlChildren $nsNode 'using') { $prefixes[(Get-WXXmlAttr $u 'prefix')] = (Get-WXXmlAttr $u 'namespace') }
        $ref = { param($r) if (-not $r) { $null } elseif ($r -match '^([^:]+):(.+)$') { "$($prefixes[$Matches[1]]):$($Matches[2])" } else { "${targetNs}:$r" } }

        # supportedOn
        foreach ($d in Get-WXXmlChildren (Get-WXXmlChild (Get-WXXmlChild $pd 'supportedOn') 'definitions') 'definition') {
            $supported["${targetNs}:$($d.GetAttribute('name'))"] = (& $str $d.GetAttribute('displayName'))
        }
        # Categorías
        foreach ($c in Get-WXXmlChildren (Get-WXXmlChild $pd 'categories') 'category') {
            $id = "${targetNs}:$($c.GetAttribute('name'))"
            $categories[$id] = [pscustomobject]@{ Id = $id; Name = (& $str $c.GetAttribute('displayName')); Parent = (& $ref (Get-WXXmlAttr (Get-WXXmlChild $c 'parentCategory') 'ref')) }
        }
        # Directivas
        foreach ($p in Get-WXXmlChildren (Get-WXXmlChild $pd 'policies') 'policy') {
            $key = Get-WXXmlAttr $p 'key'
            $presentation = $null
            $presRef = Get-WXXmlAttr $p 'presentation'
            if ($presRef -and $presRef -match '^\$\(presentation\.(.+)\)$') { $presentation = $pres[$Matches[1]] }
            $labels = @{}
            foreach ($pc in Get-WXXmlChildren $presentation) {
                $rid = Get-WXXmlAttr $pc 'refId'
                if (-not $rid) { continue }
                switch ($pc.LocalName) {
                    { $_ -in 'decimalTextBox', 'longDecimalTextBox' } { $labels[$rid] = @{ Label = $pc.InnerText.Trim(); Default = (Get-WXXmlAttr $pc 'defaultValue') } }
                    'textBox'      { $labels[$rid] = @{ Label = "$((Get-WXXmlChild $pc 'label').InnerText)"; Default = "$((Get-WXXmlChild $pc 'defaultValue').InnerText)" } }
                    'comboBox'     { $labels[$rid] = @{ Label = "$((Get-WXXmlChild $pc 'label').InnerText)"; Default = "$((Get-WXXmlChild $pc 'default').InnerText)" } }
                    'checkBox'     { $labels[$rid] = @{ Label = $pc.InnerText.Trim(); Default = ((Get-WXXmlAttr $pc 'defaultChecked') -eq 'true') } }
                    'dropdownList' { $labels[$rid] = @{ Label = $pc.InnerText.Trim(); Default = (Get-WXXmlAttr $pc 'defaultItem') } }
                    default        { $labels[$rid] = @{ Label = $pc.InnerText.Trim(); Default = $null } }
                }
            }
            $elements = @(foreach ($e in Get-WXXmlChildren (Get-WXXmlChild $p 'elements')) {
                $eid = Get-WXXmlAttr $e 'id'
                $ek = Get-WXXmlAttr $e 'key'; if (-not $ek) { $ek = $key }
                $lab = $labels[$eid]
                $el = [ordered]@{
                    Type = $e.LocalName; Id = $eid; Key = $ek; ValueName = (Get-WXXmlAttr $e 'valueName')
                    Required = ((Get-WXXmlAttr $e 'required') -eq 'true')
                    Label = $(if ($lab -and $lab.Label) { $lab.Label } else { $eid }); Default = $(if ($lab) { $lab.Default } else { $null })
                }
                switch ($e.LocalName) {
                    { $_ -in 'decimal', 'longDecimal' } {
                        $el.Min = Get-WXXmlAttr $e 'minValue'; $el.Max = Get-WXXmlAttr $e 'maxValue'
                        $el.StoreAsText = ((Get-WXXmlAttr $e 'storeAsText') -eq 'true')
                    }
                    'text' { $el.Expandable = ((Get-WXXmlAttr $e 'expandable') -eq 'true') }
                    'multiText' { }
                    'boolean' {
                        $tv = ConvertFrom-WXAdmxValue (Get-WXXmlChild $e 'trueValue'); $fv = ConvertFrom-WXAdmxValue (Get-WXXmlChild $e 'falseValue')
                        $el.True = $(if ($tv) { $tv } else { @{ Type = 'DWord'; Value = [uint32]1 } })
                        $el.False = $(if ($fv) { $fv } else { @{ Type = 'DWord'; Value = [uint32]0 } })
                    }
                    'enum' {
                        $el.Items = @(foreach ($it in Get-WXXmlChildren $e 'item') {
                            [pscustomobject]@{ Label = (& $str $it.GetAttribute('displayName')); Value = (ConvertFrom-WXAdmxValue (Get-WXXmlChild $it 'value')) }
                        })
                    }
                    'list' {
                        $el.Additive = ((Get-WXXmlAttr $e 'additive') -eq 'true')
                        $el.ExplicitValue = ((Get-WXXmlAttr $e 'explicitValue') -eq 'true')
                        $el.HasPrefix = $e.HasAttribute('valuePrefix')
                        $el.Prefix = Get-WXXmlAttr $e 'valuePrefix'
                        $el.Expandable = ((Get-WXXmlAttr $e 'expandable') -eq 'true')
                    }
                }
                [pscustomobject]$el
            })
            $class = Get-WXXmlAttr $p 'class'
            [void]$policies.Add([pscustomobject]@{
                Id           = "${targetNs}:$($p.GetAttribute('name'))"
                Name         = (& $str $p.GetAttribute('displayName'))
                Explain      = (& $str (Get-WXXmlAttr $p 'explainText'))
                SupportedRef = (& $ref (Get-WXXmlAttr (Get-WXXmlChild $p 'supportedOn') 'ref'))
                Supported    = ''
                Class        = $class
                Key          = $key
                ValueName    = (Get-WXXmlAttr $p 'valueName')
                Enabled      = (ConvertFrom-WXAdmxValue (Get-WXXmlChild $p 'enabledValue'))
                Disabled     = (ConvertFrom-WXAdmxValue (Get-WXXmlChild $p 'disabledValue'))
                EnabledList  = (ConvertFrom-WXAdmxList (Get-WXXmlChild $p 'enabledList') $key)
                DisabledList = (ConvertFrom-WXAdmxList (Get-WXXmlChild $p 'disabledList') $key)
                Elements     = $elements
                Category     = (& $ref (Get-WXXmlAttr (Get-WXXmlChild $p 'parentCategory') 'ref'))
                CategoryPath = ''
                File         = $f.Name
            })
        }
    }
    # Rutas de categoría
    $pathCache = @{}
    $getPath = $null
    $getPath = {
        param($id, $depth)
        if (-not $id -or $depth -gt 20) { return '' }
        if ($pathCache.ContainsKey($id)) { return $pathCache[$id] }
        $c = $categories[$id]
        if (-not $c) { $pathCache[$id] = ''; return '' }
        $parent = & $getPath $c.Parent ($depth + 1)
        $path = if ($parent) { "$parent\$($c.Name)" } else { $c.Name }
        $pathCache[$id] = $path
        $path
    }
    foreach ($p in $policies) {
        $p.CategoryPath = & $getPath $p.Category 0
        if ($p.SupportedRef -and $supported.ContainsKey($p.SupportedRef)) { $p.Supported = $supported[$p.SupportedRef] }
    }
    Write-WXLog "Plantillas cargadas: $($policies.Count) directivas en $($categories.Count) categorías." 'OK'
    [pscustomobject]@{ Policies = $policies.ToArray(); Categories = $categories }
}

# ---------------------------------------------------------------------
#  Lectura del registro (con caché para evaluar miles de directivas rápido)
# ---------------------------------------------------------------------
$Global:WXRegCache = @{}
function Clear-WXRegCache { $Global:WXRegCache = @{} }

function Get-WXRegKeyValues([string]$Scope, [string]$Key) {
    $ck = "$Scope|$Key"
    if ($Global:WXRegCache.ContainsKey($ck)) { return $Global:WXRegCache[$ck] }
    $root = if ($Scope -eq 'Machine') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    $vals = $null
    try {
        $k = $root.OpenSubKey($Key)
        if ($k) {
            $vals = @{}
            foreach ($n in $k.GetValueNames()) { $vals[$n] = $k.GetValue($n, $null, 'DoNotExpandEnvironmentNames') }
            $k.Close()
        }
    } catch {}
    $Global:WXRegCache[$ck] = $vals
    $vals
}

function ConvertTo-WXUInt32($v) {
    try {
        if ($v -is [int]) { return [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$v), 0) }
        return [uint32]$v
    } catch { return $null }
}

function Test-WXSpecMatch($Value, $Spec) {
    if (-not $Spec) { return $false }
    switch ($Spec.Type) {
        'DWord'  { return ((ConvertTo-WXUInt32 $Value) -eq [uint32]$Spec.Value) }
        'QWord'  { try { return ([uint64][BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$Value), 0) -eq [uint64]$Spec.Value) } catch { return $false } }
        'String' { return ("$Value" -eq "$($Spec.Value)") }
        default  { return $false }
    }
}

function Get-WXPolicyState {
    # Devuelve: Habilitada | Deshabilitada | No configurada
    param($Def, [string]$Scope)
    $on = if ($Def.Enabled) { $Def.Enabled } else { @{ Type = 'DWord'; Value = [uint32]1 } }
    $off = if ($Def.Disabled) { $Def.Disabled } else { @{ Type = 'DWord'; Value = [uint32]0 } }
    if ($Def.ValueName) {
        $vals = Get-WXRegKeyValues $Scope $Def.Key
        if ($vals -and $vals.ContainsKey($Def.ValueName)) {
            $v = $vals[$Def.ValueName]
            if (Test-WXSpecMatch $v $on) { return 'Habilitada' }
            if (Test-WXSpecMatch $v $off) { return 'Deshabilitada' }
            return 'Habilitada'
        }
        if ($off.Type -eq 'Delete' -and -not $Def.Elements -and -not $Def.EnabledList) {
            # Directivas cuyo estado "deshabilitada" es la ausencia del valor: solo detectable por Registry.pol
        }
    }
    foreach ($it in @($Def.EnabledList | Select-Object -First 1)) {
        $vals = Get-WXRegKeyValues $Scope $it.Key
        if ($vals -and $vals.ContainsKey($it.ValueName) -and (Test-WXSpecMatch $vals[$it.ValueName] $it.Value)) { return 'Habilitada' }
    }
    foreach ($it in @($Def.DisabledList | Select-Object -First 1)) {
        $vals = Get-WXRegKeyValues $Scope $it.Key
        if ($vals -and $vals.ContainsKey($it.ValueName) -and (Test-WXSpecMatch $vals[$it.ValueName] $it.Value)) { return 'Deshabilitada' }
    }
    foreach ($e in $Def.Elements) {
        $vals = Get-WXRegKeyValues $Scope $e.Key
        if (-not $vals) { continue }
        if ($e.Type -eq 'list') { if ($vals.Count -gt 0 -and $e.Key -ne $Def.Key) { return 'Habilitada' } }
        elseif ($e.ValueName -and $vals.ContainsKey($e.ValueName)) { return 'Habilitada' }
    }
    'No configurada'
}

function Get-WXPolicyElementValues {
    # Valores actuales de los elementos para rellenar el panel de edición
    param($Def, [string]$Scope)
    $r = @{}
    foreach ($e in $Def.Elements) {
        $vals = Get-WXRegKeyValues $Scope $e.Key
        switch ($e.Type) {
            'list' {
                if ($vals -and $e.Key -ne $Def.Key) {
                    $r[$e.Id] = @(foreach ($n in ($vals.Keys | Sort-Object)) { if ($e.ExplicitValue) { "$n=$($vals[$n])" } else { "$($vals[$n])" } })
                }
            }
            default {
                if (-not $vals -or -not $e.ValueName -or -not $vals.ContainsKey($e.ValueName)) { continue }
                $v = $vals[$e.ValueName]
                switch ($e.Type) {
                    'boolean' { $r[$e.Id] = (Test-WXSpecMatch $v $e.True) }
                    'enum' {
                        for ($i = 0; $i -lt $e.Items.Count; $i++) { if (Test-WXSpecMatch $v $e.Items[$i].Value) { $r[$e.Id] = $i; break } }
                    }
                    { $_ -in 'decimal', 'longDecimal' } { $r[$e.Id] = $(if ($v -is [int]) { ConvertTo-WXUInt32 $v } else { $v }) }
                    default { $r[$e.Id] = $v }
                }
            }
        }
    }
    $r
}

# ---------------------------------------------------------------------
#  Registry.pol (formato binario "PReg" v1)
# ---------------------------------------------------------------------
function Get-WXPolPath([string]$Scope) { Join-Path $Global:WXPolDir $(if ($Scope -eq 'Machine') { 'Machine\Registry.pol' } else { 'User\Registry.pol' }) }

function Read-WXPolFile([string]$Path) {
    $list = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $Path)) { return , $list }
    $b = [IO.File]::ReadAllBytes($Path)
    if ($b.Length -lt 8) { return , $list }
    $i = 8
    $readStr = {
        $start = $i
        while ($i + 1 -lt $b.Length -and -not ($b[$i] -eq 0 -and $b[$i + 1] -eq 0)) { $i += 2 }
        $s = [Text.Encoding]::Unicode.GetString($b, $start, $i - $start)
        $i += 2
        $s
    }
    while ($i -lt $b.Length - 1) {
        if (-not ($b[$i] -eq 0x5B -and $b[$i + 1] -eq 0)) { $i += 2; continue }   # '['
        $i += 2
        $key = . $readStr; $i += 2                 # ';'
        $name = . $readStr; $i += 2
        $type = [BitConverter]::ToUInt32($b, $i); $i += 4; $i += 2
        $size = [BitConverter]::ToUInt32($b, $i); $i += 4; $i += 2
        $data = New-Object byte[] $size
        if ($size -gt 0) { [Array]::Copy($b, $i, $data, 0, $size) }
        $i += $size
        $i += 2                                    # ']'
        [void]$list.Add([pscustomobject]@{ Key = $key; ValueName = $name; Type = $type; Data = $data })
    }
    , $list
}

function Write-WXPolFile([string]$Path, $Entries) {
    $dir = Split-Path $Path -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $ms = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter $ms
    $w.Write([byte[]](0x50, 0x52, 0x65, 0x67, 0x01, 0x00, 0x00, 0x00))
    $u = [Text.Encoding]::Unicode
    $sep = $u.GetBytes(';')
    foreach ($e in $Entries) {
        $w.Write($u.GetBytes('['))
        $w.Write($u.GetBytes($e.Key + [char]0)); $w.Write($sep)
        $w.Write($u.GetBytes($e.ValueName + [char]0)); $w.Write($sep)
        $w.Write([uint32]$e.Type); $w.Write($sep)
        $w.Write([uint32]$e.Data.Length); $w.Write($sep)
        if ($e.Data.Length) { $w.Write([byte[]]$e.Data) }
        $w.Write($u.GetBytes(']'))
    }
    $w.Flush()
    [IO.File]::WriteAllBytes($Path, $ms.ToArray())
    $w.Dispose()
}

function ConvertTo-WXPolData([string]$Kind, $Value) {
    $u = [Text.Encoding]::Unicode
    switch ($Kind) {
        'DWord'        { @{ Type = 4; Data = [BitConverter]::GetBytes([uint32]$Value) } }
        'QWord'        { @{ Type = 11; Data = [BitConverter]::GetBytes([uint64]$Value) } }
        'String'       { @{ Type = 1; Data = $u.GetBytes("$Value" + [char]0) } }
        'ExpandString' { @{ Type = 2; Data = $u.GetBytes("$Value" + [char]0) } }
        'MultiString'  { @{ Type = 7; Data = $u.GetBytes(((@($Value) | ForEach-Object { "$_" + [char]0 }) -join '') + [char]0) } }
    }
}

function Update-WXGptIni([string]$Scope) {
    $gpt = Join-Path $Global:WXPolDir 'gpt.ini'
    $lines = if (Test-Path -LiteralPath $gpt) { @(Get-Content -LiteralPath $gpt) } else { @('[General]') }
    $ver = 0L
    foreach ($l in $lines) { if ($l -match '^\s*Version\s*=\s*(\d+)') { $ver = [int64]$Matches[1] } }
    $machine = $ver -band 0xFFFF; $user = ($ver -shr 16) -band 0xFFFF
    if ($Scope -eq 'Machine') { $machine = ($machine + 1) % 65536 } else { $user = ($user + 1) % 65536 }
    $newVer = [int64]$user * 65536 + $machine
    $cseM = '[{35378EAC-683F-11D2-A89A-00C04FBBCFA2}{0F6B957D-509E-11D1-A7CC-0000F87571E3}]'
    $cseU = '[{35378EAC-683F-11D2-A89A-00C04FBBCFA2}{0F6B957E-509E-11D1-A7CC-0000F87571E3}]'
    $out = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($l in $lines) {
        if ($l -match '^\s*Version\s*=') { [void]$out.Add("Version=$newVer"); $seen.V = 1; continue }
        if ($l -match '^\s*gPCMachineExtensionNames\s*=\s*(.*)$') {
            $v = $Matches[1]; if ($v -notmatch [regex]::Escape($Global:WXRegistryCse)) { $v = $cseM + $v }
            [void]$out.Add("gPCMachineExtensionNames=$v"); $seen.M = 1; continue
        }
        if ($l -match '^\s*gPCUserExtensionNames\s*=\s*(.*)$') {
            $v = $Matches[1]; if ($v -notmatch [regex]::Escape($Global:WXRegistryCse)) { $v = $cseU + $v }
            [void]$out.Add("gPCUserExtensionNames=$v"); $seen.U = 1; continue
        }
        [void]$out.Add($l)
    }
    if (-not $seen.M) { [void]$out.Add("gPCMachineExtensionNames=$cseM") }
    if (-not $seen.U) { [void]$out.Add("gPCUserExtensionNames=$cseU") }
    if (-not $seen.V) { [void]$out.Add("Version=$newVer") }
    if (-not ($out | Where-Object { $_ -match '^gPCFunctionalityVersion' })) { [void]$out.Add('gPCFunctionalityVersion=2') }
    Set-Content -LiteralPath $gpt -Value $out -Encoding ASCII
}

# ---------------------------------------------------------------------
#  Aplicar una directiva
# ---------------------------------------------------------------------
function Set-WXPolicy {
    param(
        [Parameter(Mandatory)]$Def,
        [Parameter(Mandatory)][ValidateSet('Machine', 'User')][string]$Scope,
        [Parameter(Mandatory)][ValidateSet('NotConfigured', 'Enabled', 'Disabled')][string]$State,
        [hashtable]$Values = @{},
        [switch]$NoGptUpdate
    )
    $ops = New-Object System.Collections.ArrayList
    $addSpec = {
        param($k, $n, $spec)
        if (-not $spec) { return }
        if ($spec.Type -eq 'Delete') { [void]$ops.Add(@{ Key = $k; Name = $n; Action = 'Delete' }) }
        else { [void]$ops.Add(@{ Key = $k; Name = $n; Action = 'Set'; Kind = $spec.Type; Data = $spec.Value }) }
    }
    $one = @{ Type = 'DWord'; Value = [uint32]1 }; $zero = @{ Type = 'DWord'; Value = [uint32]0 }

    switch ($State) {
        'Enabled' {
            if ($Def.ValueName) { & $addSpec $Def.Key $Def.ValueName $(if ($Def.Enabled) { $Def.Enabled } else { $one }) }
            foreach ($it in $Def.EnabledList) { & $addSpec $it.Key $it.ValueName $it.Value }
            foreach ($e in $Def.Elements) {
                $v = if ($Values.ContainsKey($e.Id)) { $Values[$e.Id] } else { $e.Default }
                switch ($e.Type) {
                    'boolean' { & $addSpec $e.Key $e.ValueName $(if ($v -eq $true -or "$v" -eq 'true') { $e.True } else { $e.False }) }
                    'decimal' {
                        if ("$v" -ne '') {
                            if ($e.StoreAsText) { & $addSpec $e.Key $e.ValueName @{ Type = 'String'; Value = "$([uint32]$v)" } }
                            else { & $addSpec $e.Key $e.ValueName @{ Type = 'DWord'; Value = [uint32]$v } }
                        } elseif ($e.Required) { throw "El campo '$($e.Label)' es obligatorio." }
                    }
                    'longDecimal' { if ("$v" -ne '') { & $addSpec $e.Key $e.ValueName @{ Type = 'QWord'; Value = [uint64]$v } } }
                    'text' {
                        if ("$v" -ne '' -or -not $e.Required) { & $addSpec $e.Key $e.ValueName @{ Type = $(if ($e.Expandable) { 'ExpandString' } else { 'String' }); Value = "$v" } }
                        else { throw "El campo '$($e.Label)' es obligatorio." }
                    }
                    'enum' {
                        $idx = if ("$v" -ne '') { [int]$v } else { 0 }
                        if ($e.Items.Count -gt $idx) { & $addSpec $e.Key $e.ValueName $e.Items[$idx].Value }
                    }
                    'multiText' { & $addSpec $e.Key $e.ValueName @{ Type = 'MultiString'; Value = [string[]]@($v | Where-Object { "$_" -ne '' }) } }
                    'list' {
                        $lines = @($v | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
                        if (-not $e.Additive) { [void]$ops.Add(@{ Key = $e.Key; Name = '**delvals.'; Action = 'DelVals' }) }
                        $kind = if ($e.Expandable) { 'ExpandString' } else { 'String' }
                        $n = 0
                        foreach ($l in $lines) {
                            $n++
                            if ($e.ExplicitValue) {
                                $kv = $l -split '=', 2
                                & $addSpec $e.Key $kv[0].Trim() @{ Type = $kind; Value = $(if ($kv.Count -gt 1) { $kv[1].Trim() } else { '' }) }
                            } elseif ($e.HasPrefix) { & $addSpec $e.Key "$($e.Prefix)$n" @{ Type = $kind; Value = $l } }
                            else { & $addSpec $e.Key $l @{ Type = $kind; Value = $l } }
                        }
                    }
                }
            }
        }
        'Disabled' {
            if ($Def.ValueName) { & $addSpec $Def.Key $Def.ValueName $(if ($Def.Disabled) { $Def.Disabled } else { $zero }) }
            foreach ($it in $Def.DisabledList) { & $addSpec $it.Key $it.ValueName $it.Value }
            foreach ($e in $Def.Elements) {
                if ($e.Type -eq 'list') { [void]$ops.Add(@{ Key = $e.Key; Name = '**delvals.'; Action = 'DelVals' }) }
                elseif ($e.ValueName) { [void]$ops.Add(@{ Key = $e.Key; Name = $e.ValueName; Action = 'Delete' }) }
            }
        }
        'NotConfigured' {
            if ($Def.ValueName) { [void]$ops.Add(@{ Key = $Def.Key; Name = $Def.ValueName; Action = 'Remove' }) }
            foreach ($it in @($Def.EnabledList) + @($Def.DisabledList)) { if ($it) { [void]$ops.Add(@{ Key = $it.Key; Name = $it.ValueName; Action = 'Remove' }) } }
            foreach ($e in $Def.Elements) {
                if ($e.Type -eq 'list') { [void]$ops.Add(@{ Key = $e.Key; Name = $null; Action = 'RemoveKey' }) }
                elseif ($e.ValueName) { [void]$ops.Add(@{ Key = $e.Key; Name = $e.ValueName; Action = 'Remove' }) }
            }
        }
    }

    # 1) Registry.pol
    $polPath = Get-WXPolPath $Scope
    $pol = Read-WXPolFile $polPath
    foreach ($op in $ops) {
        $k = $op.Key
        if ($op.Action -in 'DelVals', 'RemoveKey') {
            @($pol | Where-Object { $_.Key -eq $k }) | ForEach-Object { $pol.Remove($_) }
        } else {
            $n = $op.Name
            @($pol | Where-Object { $_.Key -eq $k -and ($_.ValueName -eq $n -or $_.ValueName -eq "**del.$n") }) | ForEach-Object { $pol.Remove($_) }
        }
        switch ($op.Action) {
            'Set'     { $d = ConvertTo-WXPolData $op.Kind $op.Data; [void]$pol.Add([pscustomobject]@{ Key = $k; ValueName = $op.Name; Type = $d.Type; Data = $d.Data }) }
            'Delete'  { [void]$pol.Add([pscustomobject]@{ Key = $k; ValueName = "**del.$($op.Name)"; Type = 1; Data = [Text.Encoding]::Unicode.GetBytes(' ' + [char]0) }) }
            'DelVals' { [void]$pol.Add([pscustomobject]@{ Key = $k; ValueName = '**delvals.'; Type = 1; Data = [Text.Encoding]::Unicode.GetBytes(' ' + [char]0) }) }
        }
    }
    Write-WXPolFile $polPath $pol

    # 2) Registro en vivo (efecto inmediato)
    $root = if ($Scope -eq 'Machine') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    foreach ($op in $ops) {
        try {
            switch ($op.Action) {
                'Set' {
                    $k = $root.CreateSubKey($op.Key)
                    switch ($op.Kind) {
                        'DWord'        { $k.SetValue($op.Name, [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$op.Data), 0), 'DWord') }
                        'QWord'        { $k.SetValue($op.Name, [BitConverter]::ToInt64([BitConverter]::GetBytes([uint64]$op.Data), 0), 'QWord') }
                        'String'       { $k.SetValue($op.Name, "$($op.Data)", 'String') }
                        'ExpandString' { $k.SetValue($op.Name, "$($op.Data)", 'ExpandString') }
                        'MultiString'  { $k.SetValue($op.Name, [string[]]@($op.Data), 'MultiString') }
                    }
                    $k.Close()
                }
                { $_ -in 'Delete', 'Remove' } {
                    $k = $root.OpenSubKey($op.Key, $true)
                    if ($k) { $k.DeleteValue($op.Name, $false); $k.Close() }
                }
                { $_ -in 'DelVals', 'RemoveKey' } {
                    $k = $root.OpenSubKey($op.Key, $true)
                    if ($k) { foreach ($n in $k.GetValueNames()) { $k.DeleteValue($n, $false) }; $k.Close() }
                }
            }
        } catch { Write-WXLog "   $($op.Key)\$($op.Name): $($_.Exception.Message)" 'ERROR' }
    }
    if (-not $NoGptUpdate) { Update-WXGptIni $Scope }
    Clear-WXRegCache
    $label = @{ Enabled = 'Habilitada'; Disabled = 'Deshabilitada'; NotConfigured = 'No configurada' }[$State]
    Write-WXLog "Directiva [$(if ($Scope -eq 'Machine') { 'Equipo' } else { 'Usuario' })] '$($Def.Name)' -> $label" 'OK'
}

function Reset-WXAllLocalPolicies {
    # Borra TODAS las directivas locales (Equipo y Usuario), incluidos los valores ya escritos en el registro
    foreach ($scope in 'Machine', 'User') {
        $path = Get-WXPolPath $scope
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $bak = Join-Path $Global:WXBackupDir ('Registry_{0}_{1:yyyyMMdd_HHmmss}.pol' -f $scope, (Get-Date))
        Copy-Item -LiteralPath $path -Destination $bak -Force
        $root = if ($scope -eq 'Machine') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
        $n = 0
        foreach ($e in Read-WXPolFile $path) {
            if ($e.ValueName -like '**del*') { continue }
            try { $k = $root.OpenSubKey($e.Key, $true); if ($k) { $k.DeleteValue($e.ValueName, $false); $k.Close(); $n++ } } catch {}
        }
        Remove-Item -LiteralPath $path -Force
        Update-WXGptIni $scope
        Write-WXLog "Directivas locales de $(if ($scope -eq 'Machine') { 'Equipo' } else { 'Usuario' }) restablecidas ($n valores borrados, copia: $bak)" 'OK'
    }
    Clear-WXRegCache
    Invoke-WXNative gpupdate.exe @('/force') -Oem | Out-Null
}

function Restore-WXPolBackup([string]$File, [string]$Scope) {
    # Restaura una copia .pol: reescribe el archivo y vuelve a aplicar sus valores
    $entries = Read-WXPolFile $File
    Write-WXPolFile (Get-WXPolPath $Scope) $entries
    Update-WXGptIni $Scope
    Invoke-WXNative gpupdate.exe @('/force') -Oem | Out-Null
    Write-WXLog "Restauradas $($entries.Count) entradas desde $File" 'OK'
}
