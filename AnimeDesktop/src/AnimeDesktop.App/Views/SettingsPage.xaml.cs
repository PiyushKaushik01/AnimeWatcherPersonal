using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using AnimeDesktop_App.Configuration;
using AnimeDesktop_App.Services;

namespace AnimeDesktop_App.Views;

public sealed partial class SettingsPage : Page
{
    private readonly AniListAccountService _account = new();

    public SettingsPage() => InitializeComponent();

    private void Page_Loaded(object sender, RoutedEventArgs e)
    {
        RedirectText.Text = AppSettings.AniListRedirectUri;
        ClientIdBox.Text = AppSettings.ReadAniListClientId();
        ClientSecretBox.Password = _account.GetClientSecret() ?? string.Empty;
        UpdateAccountState();
    }

    private async void Connect_Click(object sender, RoutedEventArgs e)
    {
        var clientId = ClientIdBox.Text.Trim();
        var clientSecret = ClientSecretBox.Password.Trim();
        if (!int.TryParse(clientId, out _))
        {
            ConnectionMessage.Text = "Enter the numeric Client ID from your AniList developer app.";
            return;
        }
        if (string.IsNullOrWhiteSpace(clientSecret))
        {
            ConnectionMessage.Text = "Enter the Client Secret from your AniList developer app.";
            return;
        }

        ConnectButton.IsEnabled = false;
        ConnectButton.Content = "Waiting for AniList…";
        ConnectionMessage.Text = "Approve Mangazine in your browser to link the account.";
        try
        {
            AppSettings.SaveAniListClientId(clientId);
            var name = await _account.ConnectAsync(clientId, clientSecret);
            ConnectionMessage.Text = $"Connected as {name}.";
        }
        catch (Exception exception)
        {
            ConnectionMessage.Text = exception.Message;
        }
        finally
        {
            ConnectButton.IsEnabled = true;
            ConnectButton.Content = "Link AniList account";
            UpdateAccountState();
        }
    }

    private void Disconnect_Click(object sender, RoutedEventArgs e)
    {
        _account.Disconnect();
        ConnectionMessage.Text = "AniList account disconnected.";
        UpdateAccountState();
    }

    private async void CopyRedirect_Click(object sender, RoutedEventArgs e)
    {
        var package = new DataPackage();
        package.SetText(AppSettings.AniListRedirectUri);
        Clipboard.SetContent(package);
        ConnectionMessage.Text = "Redirect URL copied.";
        await Task.CompletedTask;
    }

    private void OpenDeveloperApps_Click(object sender, RoutedEventArgs e) =>
        Process.Start(new ProcessStartInfo("https://anilist.co/settings/developer") { UseShellExecute = true });

    private void UpdateAccountState()
    {
        var linkedName = _account.LinkedUserName;
        var linked = _account.IsLinked && !string.IsNullOrWhiteSpace(linkedName);
        ClientSetupPanel.Visibility = linked ? Visibility.Collapsed : Visibility.Visible;
        ConnectedPanel.Visibility = linked ? Visibility.Visible : Visibility.Collapsed;
        AccountStatus.Text = linked ? $"Connected · {linkedName}" : "Not connected";
    }
}
