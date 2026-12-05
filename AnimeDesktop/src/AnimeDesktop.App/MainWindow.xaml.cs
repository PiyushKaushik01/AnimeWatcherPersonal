using Microsoft.UI.Xaml;
using Microsoft.UI;

namespace AnimeDesktop_App;

public sealed partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        AppWindow.SetIcon("Assets/AppIcon.ico");
        AppWindow.TitleBar.BackgroundColor = Colors.Black;
        AppWindow.TitleBar.ButtonBackgroundColor = Colors.Black;
        AppWindow.TitleBar.ButtonForegroundColor = Colors.White;
        AppWindow.TitleBar.ButtonHoverBackgroundColor = ColorHelper.FromArgb(255, 32, 32, 32);
        AppWindow.TitleBar.ButtonHoverForegroundColor = Colors.White;
        AppWindow.TitleBar.ButtonPressedBackgroundColor = ColorHelper.FromArgb(255, 54, 54, 54);
        AppWindow.TitleBar.ButtonPressedForegroundColor = Colors.White;
        RootFrame.Navigate(typeof(MainPage));
    }
}
