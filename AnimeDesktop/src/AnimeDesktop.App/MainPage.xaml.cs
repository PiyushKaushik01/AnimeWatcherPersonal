using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;

namespace AnimeDesktop_App;

public sealed partial class MainPage : Page
{
    private bool _initialized;

    public MainPage()
    {
        InitializeComponent();
        Loaded += MainPage_Loaded;
    }

    private async void MainPage_Loaded(object sender, RoutedEventArgs e)
    {
        if (_initialized)
        {
            return;
        }

        _initialized = true;
        try
        {
            await AnimeFrontend.EnsureCoreWebView2Async();
            AnimeFrontend.CoreWebView2.Settings.AreDefaultContextMenusEnabled = true;
            AnimeFrontend.CoreWebView2.Settings.IsStatusBarEnabled = false;
            AnimeFrontend.CoreWebView2.SetVirtualHostNameToFolderMapping(
                "anime.local",
                Path.Combine(AppContext.BaseDirectory, "Frontend example"),
                CoreWebView2HostResourceAccessKind.Allow);
            AnimeFrontend.Source = new Uri("https://anime.local/index.html");
            LoadingIndicator.Visibility = Visibility.Collapsed;
        }
        catch (Exception exception)
        {
            LoadingIndicator.IsActive = false;
            Content = new TextBlock
            {
                Text = $"The anime frontend could not start. {exception.Message}",
                Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.White),
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(32)
            };
        }
    }
}
