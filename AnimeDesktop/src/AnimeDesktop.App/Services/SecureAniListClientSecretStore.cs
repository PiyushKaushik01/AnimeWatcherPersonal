using System.Security.Cryptography;
using System.Text;
using AnimeDesktop_App.Configuration;

namespace AnimeDesktop_App.Services;

public sealed class SecureAniListClientSecretStore
{
    private static readonly byte[] Entropy = SHA256.HashData(Encoding.UTF8.GetBytes("Mangazine.AniList.ClientSecret.v1"));

    public string? Read()
    {
        if (!File.Exists(AppSettings.AniListClientSecretPath)) return null;
        var encrypted = File.ReadAllBytes(AppSettings.AniListClientSecretPath);
        var clear = ProtectedData.Unprotect(encrypted, Entropy, DataProtectionScope.CurrentUser);
        try { return Encoding.UTF8.GetString(clear); }
        finally { CryptographicOperations.ZeroMemory(clear); }
    }

    public void Save(string secret)
    {
        Directory.CreateDirectory(AppSettings.AppDataDirectory);
        var clear = Encoding.UTF8.GetBytes(secret);
        try
        {
            var encrypted = ProtectedData.Protect(clear, Entropy, DataProtectionScope.CurrentUser);
            File.WriteAllBytes(AppSettings.AniListClientSecretPath, encrypted);
        }
        finally { CryptographicOperations.ZeroMemory(clear); }
    }

    public void Delete()
    {
        if (File.Exists(AppSettings.AniListClientSecretPath)) File.Delete(AppSettings.AniListClientSecretPath);
    }
}
