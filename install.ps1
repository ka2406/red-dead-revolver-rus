param([string]$GameDir, [switch]$Uninstall)
# Русификатор Red Dead Revolver для порта RDR-XBERecomp
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$patch = Join-Path $here 'rdr-rus.patch'

Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Collections.Generic;

public static class RdrRusPatch {
    const int B = 2048;

    public static string Sha1(string path) {
        using (var s = File.OpenRead(path)) using (var h = SHA1.Create())
            return BitConverter.ToString(h.ComputeHash(s)).Replace("-", "").ToLowerInvariant();
    }

    static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }

    // Returns lines "OK|path", "SKIP|path", "OPT|path", "BAD|path", "MISS|path"
    public static List<string> Apply(string patchFile, string root, string backupDir, bool dryRun) {
        var res = new List<string>();
        using (var pf = File.OpenRead(patchFile)) using (var r = new BinaryReader(pf)) {
            if (Encoding.ASCII.GetString(r.ReadBytes(6)) != "RDRRUS") throw new Exception("not a patch file");
            r.ReadUInt16();
            uint n = r.ReadUInt32();
            for (uint k = 0; k < n; k++) {
                string rel = Encoding.UTF8.GetString(r.ReadBytes(r.ReadUInt16()));
                bool optional = r.ReadByte() == 1;
                long baseSize = r.ReadInt64(); string baseSha = Hex(r.ReadBytes(20));
                long tgtSize = r.ReadInt64(); string tgtSha = Hex(r.ReadBytes(20));
                long clen = r.ReadInt64();
                string cur = Path.Combine(root, rel.Replace('/', Path.DirectorySeparatorChar));
                if (!File.Exists(cur)) { pf.Seek(clen, SeekOrigin.Current); res.Add("MISS|" + rel); continue; }
                long len = new FileInfo(cur).Length;
                string have = (len == tgtSize || len == baseSize) ? Sha1(cur) : "";
                if (have == tgtSha) { pf.Seek(clen, SeekOrigin.Current); res.Add("SKIP|" + rel); continue; }
                if (have != baseSha) { pf.Seek(clen, SeekOrigin.Current); res.Add((optional ? "OPT|" : "BAD|") + rel); continue; }
                byte[] comp = r.ReadBytes((int)clen);
                if (dryRun) { res.Add("OK|" + rel); continue; }
                string tmp = cur + ".rus_tmp";
                using (var src = File.OpenRead(cur))
                using (var dst = File.Create(tmp))
                using (var ops = new BinaryReader(new DeflateStream(new MemoryStream(comp), CompressionMode.Decompress))) {
                    var buf = new byte[B * 256];
                    while (true) {
                        byte op = ops.ReadByte();
                        if (op == 2) break;
                        if (op == 0) {
                            long blk = ops.ReadUInt32(); long cnt = ops.ReadUInt32();
                            src.Seek(blk * B, SeekOrigin.Begin);
                            long left = cnt * B;
                            while (left > 0) {
                                int want = (int)Math.Min(buf.Length, left);
                                int got = 0;
                                while (got < want) { int g = src.Read(buf, got, want - got); if (g <= 0) break; got += g; }
                                if (got < want) Array.Clear(buf, got, want - got);
                                dst.Write(buf, 0, want); left -= want;
                            }
                        } else if (op == 1) {
                            long cnt = ops.ReadUInt32();
                            for (long i = 0; i < cnt; i++) dst.Write(ops.ReadBytes(B), 0, B);
                        } else throw new Exception("bad patch op in " + rel);
                    }
                    dst.SetLength(tgtSize);
                }
                if (Sha1(tmp) != tgtSha) { File.Delete(tmp); res.Add("BAD|" + rel); continue; }
                string bak = Path.Combine(backupDir, rel.Replace('/', Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(bak));
                if (File.Exists(bak)) File.Delete(cur); else File.Move(cur, bak);
                File.Move(tmp, cur);
                res.Add("OK|" + rel);
            }
        }
        return res;
    }
}
'@

function Find-Game([string]$d) {
    foreach ($c in @($d, $here, (Split-Path -Parent $here))) {
        if ($c -and (Test-Path (Join-Path $c 'RDR.exe')) -and (Test-Path (Join-Path $c 'assets'))) { return (Resolve-Path $c).Path }
    }
    return $null
}

function Clear-PortCache([string]$root) {
    $z = Join-Path $root 'hdd\Z'
    if (Test-Path $z) { Get-ChildItem $z -Directory -Filter 'lvls_*' | Remove-Item -Recurse -Force }
}

Write-Host ''
Write-Host '  Red Dead Revolver - русификатор для RDR-XBERecomp' -ForegroundColor Yellow
Write-Host ''

$root = Find-Game $GameDir
while (-not $root) {
    $GameDir = Read-Host '  Укажи папку порта (где лежат RDR.exe и папка assets)'
    $GameDir = $GameDir.Trim('"', ' ')
    $root = Find-Game $GameDir
    if (-not $root) { Write-Host '  Там нет RDR.exe и папки assets, попробуй ещё раз.' -ForegroundColor Red }
}
Write-Host "  Папка игры: $root"
$backup = Join-Path $root '_rus_backup'

if (Get-Process -Name RDR -ErrorAction SilentlyContinue) {
    Write-Host '  Сначала закрой игру (RDR.exe).' -ForegroundColor Red; exit 1
}

if ($Uninstall) {
    if (-not (Test-Path $backup)) { Write-Host '  Резервной копии нет, удалять нечего.' -ForegroundColor Red; exit 1 }
    $files = Get-ChildItem $backup -Recurse -File
    foreach ($f in $files) {
        $dst = Join-Path $root $f.FullName.Substring($backup.Length + 1)
        Move-Item -Force $f.FullName $dst
    }
    Remove-Item -Recurse -Force $backup
    Clear-PortCache $root
    Write-Host "  Готово: вернул $($files.Count) оригинальных файлов." -ForegroundColor Green
    exit 0
}

if (-not (Test-Path $patch)) { Write-Host "  Не найден файл $patch" -ForegroundColor Red; exit 1 }

Write-Host '  Проверяю файлы игры...'
$check = [RdrRusPatch]::Apply($patch, $root, $backup, $true)
$bad = @($check | Where-Object { $_ -like 'BAD|*' -or $_ -like 'MISS|*' })
if ($bad.Count) {
    Write-Host ''
    Write-Host '  Эти файлы не совпадают с оригинальной американской (NTSC) версией:' -ForegroundColor Red
    $bad | ForEach-Object { Write-Host ('    ' + $_.Split('|')[1]) }
    Write-Host ''
    Write-Host '  Нужны чистые файлы с американского образа Xbox. Ничего не изменено.' -ForegroundColor Red
    exit 1
}
$todo = @($check | Where-Object { $_ -like 'OK|*' }).Count
if ($todo -eq 0) { Write-Host '  Русификатор уже установлен.' -ForegroundColor Green; exit 0 }

Write-Host "  Устанавливаю ($todo файлов, это займёт минуту-две)..."
$res = [RdrRusPatch]::Apply($patch, $root, $backup, $false)
Clear-PortCache $root
$failed = @($res | Where-Object { $_ -like 'BAD|*' })
$opt = @($res | Where-Object { $_ -like 'OPT|*' })
Write-Host ''
if ($failed.Count) {
    Write-Host '  Не удалось пропатчить:' -ForegroundColor Red
    $failed | ForEach-Object { Write-Host ('    ' + $_.Split('|')[1]) }
    exit 1
}
Write-Host '  Готово! Игра переведена.' -ForegroundColor Green
if ($opt.Count) {
    Write-Host '  Меню настроек самого порта осталось на английском: у тебя другая версия RDR.exe.' -ForegroundColor Yellow
}
Write-Host '  Оригиналы сохранены в _rus_backup. Удалить русификатор: uninstall.bat'
Write-Host '  Первый запуск будет дольше обычного: порт заново соберёт файлы.'
