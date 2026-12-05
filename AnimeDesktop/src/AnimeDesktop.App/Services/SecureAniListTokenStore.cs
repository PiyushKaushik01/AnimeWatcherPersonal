using System.Security.Cryptography;
using System.Text;
using AnimeDesktop_App.Configuration;

namespace AnimeDesktop_App.Services;

public sealed class SecureAniListTokenStore
{
    private static readonly byte[] Entropy = SHA256.HashData(Encoding.UTF8.GetBytes("Mangazine.AniList.Token.v1"));

    public bool HasToken => File.Exists(AppSettings.AniListTokenPath);

    public string? Read()
    {
        if (!File.Exists(AppSettings.AniListTokenPath))
        {
            return null;
        }

        var encrypted = File.ReadAllBytes(AppSettings.AniListTokenPath);
        var clear = ProtectedData.Unprotect(encrypted, Entropy, DataProtectionScope.CurrentUser);
        try
        {
            return Encoding.UTF8.GetString(clear);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(clear);
        }
    }

    public void Save(string token)
    {
        Directory.CreateDirectory(AppSettings.AppDataDirectory);
        var clear = Encoding.UTF8.GetBytes(token);
        try
        {
            var encrypted = ProtectedData.Protect(clear, Entropy, DataProtectionScope.CurrentUser);
            File.WriteAllBytes(AppSettings.AniListTokenPath, encrypted);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(clear);
        }
    }

    public void Delete()
    {
        if (File.Exists(AppSettings.AniListTokenPath))
        {
            File.Delete(AppSettings.AniListTokenPath);
        }
    }
}
