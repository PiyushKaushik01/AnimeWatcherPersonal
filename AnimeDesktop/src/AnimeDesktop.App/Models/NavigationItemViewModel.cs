using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;

namespace AnimeDesktop_App.Models;

public sealed class NavigationItemViewModel : INotifyPropertyChanged
{
    private bool _isSelected;
    private bool _isCompact;

    public NavigationItemViewModel(AppSection section, string label, string glyph)
    {
        Section = section;
        Label = label;
        Glyph = glyph;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public AppSection Section { get; }

    public string Label { get; }

    public string Glyph { get; }

    public bool IsSelected
    {
        get => _isSelected;
        set
        {
            if (_isSelected == value)
            {
                return;
            }

            _isSelected = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(SelectionVisibility));
            OnPropertyChanged(nameof(ItemStatus));
        }
    }

    public bool IsCompact
    {
        get => _isCompact;
        set
        {
            if (_isCompact == value)
            {
                return;
            }

            _isCompact = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(LabelVisibility));
        }
    }

    public Visibility LabelVisibility => IsCompact ? Visibility.Collapsed : Visibility.Visible;

    public Visibility SelectionVisibility => IsSelected ? Visibility.Visible : Visibility.Collapsed;

    public string ItemStatus => IsSelected ? "Current section" : string.Empty;

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}
