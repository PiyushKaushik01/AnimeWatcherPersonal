namespace AnimeDesktop_App.Configuration;

public static class AppSettings
{
    public const string AniListUserName = "VladSaora";
    public const string AniListClientIdPlaceholder = "";
    public const string AniListRedirectUri = "http://127.0.0.1:47621/oauth/callback/";

    public static string AppDataDirectory { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Mangazine");

    public static string AniListClientIdPath => Path.Combine(AppDataDirectory, "anilist-client-id.txt");

    public static string AniListTokenPath => Path.Combine(AppDataDirectory, "anilist-token.dpapi");

    public static string AniListClientSecretPath => Path.Combine(AppDataDirectory, "anilist-client-secret.dpapi");

    public static string ReadAniListClientId()
    {
        if (!File.Exists(AniListClientIdPath))
        {
            return AniListClientIdPlaceholder;
        }

        return File.ReadAllText(AniListClientIdPath).Trim();
    }

    public static void SaveAniListClientId(string clientId)
    {
        Directory.CreateDirectory(AppDataDirectory);
        File.WriteAllText(AniListClientIdPath, clientId.Trim());
    }
}
