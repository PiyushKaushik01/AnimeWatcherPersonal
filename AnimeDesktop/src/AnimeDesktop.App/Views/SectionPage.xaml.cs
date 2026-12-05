using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Navigation;
using AnimeDesktop_App.Models;
using AnimeDesktop_App.ViewModels;

namespace AnimeDesktop_App.Views;

public sealed partial class SectionPage : Page
{
    public SectionPageViewModel ViewModel { get; private set; } = new(AppSection.Home);

    public SectionPage()
    {
        InitializeComponent();
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        if (e.Parameter is AppSection section)
        {
            ViewModel = new SectionPageViewModel(section);
            Bindings.Update();
        }
    }
}
