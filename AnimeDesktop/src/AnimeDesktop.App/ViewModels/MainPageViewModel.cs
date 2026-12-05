using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using AnimeDesktop_App.Models;

namespace AnimeDesktop_App.ViewModels;

public sealed class MainPageViewModel : INotifyPropertyChanged
{
    private bool _isCompact;
    private NavigationItemViewModel _selectedItem;
    private bool _isSettingsSelected;

    public MainPageViewModel()
    {
        PrimaryNavigation = new ObservableCollection<NavigationItemViewModel>
        {
            new(AppSection.Home, "Home", "\uE80F"),
            new(AppSection.Discover, "Discover", "\uE721"),
            new(AppSection.MyList, "My List", "\uE8FD"),
            new(AppSection.Manga, "Manga", "\uE736"),
            new(AppSection.History, "History", "\uE81C")
        };

        _selectedItem = PrimaryNavigation[0];
        _selectedItem.IsSelected = true;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public ObservableCollection<NavigationItemViewModel> PrimaryNavigation { get; }

    public GridLength SidebarColumnWidth => new(
        (double)App.Current.Resources[IsCompact ? "SidebarCompactWidth" : "SidebarExpandedWidth"]);

    public Visibility BrandTextVisibility => IsCompact ? Visibility.Collapsed : Visibility.Visible;

    public bool IsSettingsSelected => _isSettingsSelected;

    public string SettingsItemStatus => IsSettingsSelected ? "Current section" : string.Empty;

    public Visibility SettingsSelectionVisibility =>
        IsSettingsSelected ? Visibility.Visible : Visibility.Collapsed;

    public bool IsCompact
    {
        get => _isCompact;
        private set
        {
            if (_isCompact == value)
            {
                return;
            }

            _isCompact = value;
            foreach (var item in PrimaryNavigation)
            {
                item.IsCompact = value;
            }

            OnPropertyChanged();
            OnPropertyChanged(nameof(SidebarColumnWidth));
            OnPropertyChanged(nameof(BrandTextVisibility));
            OnPropertyChanged(nameof(CompactButtonLabel));
            OnPropertyChanged(nameof(CompactButtonGlyph));
        }
    }

    public ElementTheme CurrentTheme => ElementTheme.Dark;

    public string CompactButtonLabel => IsCompact ? "Expand sidebar" : "Compact sidebar";

    public string CompactButtonGlyph => IsCompact ? "\uE76C" : "\uE76B";


    public void NavigateTo(NavigationItemViewModel destination)
    {
        if (ReferenceEquals(destination, _selectedItem))
        {
            destination.IsSelected = true;
            return;
        }

        _selectedItem.IsSelected = false;
        destination.IsSelected = true;
        _selectedItem = destination;
        _isSettingsSelected = false;
        OnPropertyChanged(nameof(IsSettingsSelected));
        OnPropertyChanged(nameof(SettingsSelectionVisibility));
        OnPropertyChanged(nameof(SettingsItemStatus));
    }

    public void NavigateTo(AppSection section)
    {
        if (section == AppSection.Settings)
        {
            NavigateToSettings();
            return;
        }

        var destination = PrimaryNavigation.First(item => item.Section == section);
        NavigateTo(destination);
    }

    public void NavigateToSettings()
    {
        _selectedItem.IsSelected = false;
        _selectedItem = new NavigationItemViewModel(AppSection.Settings, "Settings", "\uE713")
        {
            IsSelected = true,
            IsCompact = IsCompact
        };
        _isSettingsSelected = true;
        OnPropertyChanged(nameof(IsSettingsSelected));
        OnPropertyChanged(nameof(SettingsSelectionVisibility));
        OnPropertyChanged(nameof(SettingsItemStatus));
    }

    public void ToggleCompactMode() => IsCompact = !IsCompact;

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}
