<#
    Pilotage de l'assistant d'installation à l'écran (essais automatiques) : lit les textes affichés, clique, photographie.
    Chargé par Essayer-Installateur.ps1.
#>
Add-Type -ReferencedAssemblies 'System.Drawing' -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

public class Controle { public IntPtr H; public int Id; public string Classe; public string Texte; public bool Visible; public bool Actif; }

public static class Ecran {
    delegate bool Rappel(IntPtr h, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int G, H, D, B; }
    [DllImport("user32.dll")] static extern bool EnumWindows(Rappel r, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, Rappel r, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeoutW(IntPtr h, uint m, IntPtr w, StringBuilder l, uint f, uint t, out IntPtr r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeoutW(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);

    static Controle Lire(IntPtr h) {
        StringBuilder c = new StringBuilder(200), t = new StringBuilder(20000); IntPtr r;
        GetClassNameW(h, c, 200);
        SendMessageTimeoutW(h, 0x0D, (IntPtr)20000, t, 2, 2000, out r); // WM_GETTEXT
        return new Controle { H = h, Id = GetDlgCtrlID(h), Classe = c.ToString(), Texte = t.ToString().Replace('\u00a0', ' '), Visible = IsWindowVisible(h), Actif = IsWindowEnabled(h) };
    }
    // Boîtes de dialogue visibles d'un programme (l'assistant, et la question éventuellement posée par-dessus)
    public static List<Controle> Fenetres(int processus) {
        List<Controle> l = new List<Controle>();
        EnumWindows(delegate(IntPtr h, IntPtr x) {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p == processus && IsWindowVisible(h)) { Controle c = Lire(h); if (c.Classe == "#32770") l.Add(c); }
            return true;
        }, IntPtr.Zero);
        return l;
    }
    public static List<Controle> Contenu(IntPtr fenetre) {
        List<Controle> l = new List<Controle>();
        EnumChildWindows(fenetre, delegate(IntPtr h, IntPtr x) { l.Add(Lire(h)); return true; }, IntPtr.Zero);
        return l;
    }
    public static bool Cochee(IntPtr h) { IntPtr r; SendMessageTimeoutW(h, 0xF0, IntPtr.Zero, (string)null, 2, 2000, out r); return r == (IntPtr)1; } // BM_GETCHECK
    public static void Cliquer(IntPtr h) { PostMessageW(h, 0xF5, IntPtr.Zero, IntPtr.Zero); } // BM_CLICK
    public static void Ecrire(IntPtr h, string texte) { IntPtr r; SendMessageTimeoutW(h, 0x0C, IntPtr.Zero, texte, 2, 2000, out r); } // WM_SETTEXT
    public static void Photographier(IntPtr h, string fichier) {
        RECT r; GetWindowRect(h, out r);
        using (Bitmap b = new Bitmap(Math.Max(1, r.D - r.G), Math.Max(1, r.B - r.H)))
        using (Graphics g = Graphics.FromImage(b)) {
            IntPtr dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc);
            b.Save(fichier, ImageFormat.Png);
        }
    }
}
'@

$script:Assistant = $null      # processus en cours
$script:DossierPhotos = '.'

function Open-Assistant([string]$Programme) { $script:Assistant = Start-Process -FilePath $Programme -PassThru }
# Le désinstallateur se recopie dans un dossier temporaire et continue de là : on suit le programme qui montre la fenêtre
function Open-Desinstallateur([string]$Programme) {
    Start-Process -FilePath $Programme | Out-Null
    $limite = (Get-Date).AddSeconds(30)
    do { Start-Sleep -Milliseconds 300; $script:Assistant = Get-Process | Where-Object { $_.MainWindowTitle -like '*Sentinelle XDR*' } | Select-Object -First 1 } until ($null -ne $script:Assistant -or (Get-Date) -gt $limite)
}
function Get-Controles {
    $liste = @()
    foreach ($fenetre in [Ecran]::Fenetres($script:Assistant.Id)) { $liste += [Ecran]::Contenu($fenetre.H) }
    return @($liste | Where-Object { $_.Visible })
}
# Attend qu'un texte soit affiché dans l'assistant ; rend le contrôle qui le porte, ou $null après le délai.
function Wait-Texte([string]$Motif, [int]$Secondes = 30) {
    $limite = (Get-Date).AddSeconds($Secondes)
    do {
        $trouve = Get-Controles | Where-Object { $_.Texte -match $Motif } | Select-Object -First 1
        if ($null -ne $trouve) { return $trouve }
        Start-Sleep -Milliseconds 300
    } until ((Get-Date) -gt $limite -or $script:Assistant.HasExited)
    return $null
}
# Clique sur le premier bouton (case, choix) visible et actif dont le texte correspond ; attend qu'il soit actif.
function Push-Bouton([string]$Motif, [int]$Secondes = 20) {
    $limite = (Get-Date).AddSeconds($Secondes)
    do {
        $bouton = Get-Controles | Where-Object { $_.Classe -eq 'Button' -and $_.Actif -and ($_.Texte -replace '&', '') -match $Motif } | Select-Object -First 1
        if ($null -ne $bouton) { [Ecran]::Cliquer($bouton.H); Start-Sleep -Milliseconds 700; return $true }
        Start-Sleep -Milliseconds 300
    } until ((Get-Date) -gt $limite -or $script:Assistant.HasExited)
    return $false
}
# Coche ou décoche une case ; rend l'état où elle se trouvait
function Set-Case([string]$Motif, [bool]$Cochee) {
    $case = Get-Controles | Where-Object { $_.Classe -eq 'Button' -and ($_.Texte -replace '&', '') -match $Motif } | Select-Object -First 1
    if ($null -eq $case) { return $null }
    $avant = [Ecran]::Cochee($case.H)
    if ($avant -ne $Cochee) { [Ecran]::Cliquer($case.H); Start-Sleep -Milliseconds 300 }
    return $avant
}
function Set-Champ([string]$Texte) {
    $champ = Get-Controles | Where-Object { $_.Classe -eq 'Edit' } | Select-Object -First 1
    [Ecran]::Ecrire($champ.H, $Texte)
}
function Save-Photo([string]$Nom) {
    $n = 0
    foreach ($fenetre in [Ecran]::Fenetres($script:Assistant.Id)) {
        $suffixe = ''; if ($n -gt 0) { $suffixe = '-' + $n }
        [Ecran]::Photographier($fenetre.H, (Join-Path $script:DossierPhotos ($Nom + $suffixe + '.png')))
        $n++
    }
}
