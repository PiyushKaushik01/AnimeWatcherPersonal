using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using AnimeDesktop_App.ViewModels;

namespace AnimeDesktop_App.Views;

public sealed partial class SearchPage : Page
{
    public SearchPageViewModel ViewModel { get; } = new();
    private bool _loaded;
    private bool _suppressFilterChanges;
    private CancellationTokenSource? _debounce;

    public SearchPage() => InitializeComponent();

    private async void Page_Loaded(object sender, RoutedEventArgs e)
    {
        if (_loaded) return;
        SortFilter.SelectedIndex = 0;
        _loaded = true;
        await RunSearchAsync();
    }

    private async void SearchBox_TextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (_loaded && args.Reason == AutoSuggestionBoxTextChangeReason.UserInput)
            await DebounceSearchAsync();
    }

    private async void SearchBox_QuerySubmitted(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        ViewModel.Query = args.QueryText;
        await RunSearchAsync();
    }

    private async void Filter_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loaded && !_suppressFilterChanges) await RunSearchAsync();
    }

    private async void ClearFilters_Click(object sender, RoutedEventArgs e)
    {
        _suppressFilterChanges = true;
        SearchBox.Text = string.Empty;
        ViewModel.Query = string.Empty;
        SeasonFilter.SelectedIndex = 0;
        YearFilter.SelectedIndex = 0;
        StatusFilter.SelectedIndex = 0;
        FormatFilter.SelectedIndex = 0;
        SortFilter.SelectedIndex = 0;
        _suppressFilterChanges = false;
        await RunSearchAsync();
    }

    private async Task DebounceSearchAsync()
    {
        _debounce?.Cancel();
        _debounce?.Dispose();
        _debounce = new CancellationTokenSource();
        var token = _debounce.Token;
        try
        {
            await Task.Delay(280, token);
            ViewModel.Query = SearchBox.Text;
            await RunSearchAsync();
        }
        catch (OperationCanceledException) { }
    }

    private Task RunSearchAsync() => ViewModel.SearchAsync(
        SelectedTag(SeasonFilter) as string,
        int.TryParse(SelectedTag(YearFilter)?.ToString(), out var year) && year > 0 ? year : null,
        SelectedTag(StatusFilter) as string,
        SelectedTag(FormatFilter) as string,
        SelectedTag(SortFilter) as string ?? "POPULARITY_DESC");

    private static object? SelectedTag(ComboBox combo) => (combo.SelectedItem as ComboBoxItem)?.Tag;

    private void EditStatusButton_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button button && button.DataContext is AnimeCardViewModel card)
        {
            var menu = new MenuFlyout();
            AddStatus(menu, card, "CURRENT", "Watching");
            AddStatus(menu, card, "COMPLETED", "Completed");
            AddStatus(menu, card, "PLANNING", "Plan to watch");
            AddStatus(menu, card, "PAUSED", "Paused");
            AddStatus(menu, card, "DROPPED", "Dropped");
            button.Flyout = menu;
            menu.ShowAt(button);
        }
    }

    private void AddStatus(MenuFlyout menu, AnimeCardViewModel card, string status, string label)
    {
        var item = new MenuFlyoutItem { Text = label, Tag = (card, status) };
        item.Click += StatusMenuItem_Click;
        menu.Items.Add(item);
    }

    private async void StatusMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is MenuFlyoutItem { Tag: ValueTuple<AnimeCardViewModel, string> selection })
            await ViewModel.ChangeStatusAsync(selection.Item1, selection.Item2);
    }

    private void Card_PointerEntered(object sender, PointerRoutedEventArgs e) => AnimateCard(sender as UIElement, true);
    private void Card_PointerExited(object sender, PointerRoutedEventArgs e) => AnimateCard(sender as UIElement, false);

    private static void AnimateCard(UIElement? element, bool hovered)
    {
        if (element is not FrameworkElement framework) return;
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.CenterPoint = new Vector3((float)(framework.ActualWidth / 2), (float)(framework.ActualHeight / 2), 0);
        var scale = (double)App.Current.Resources["PosterHoverScale"];
        var seconds = (double)App.Current.Resources["PosterHoverDurationSeconds"];
        var animation = visual.Compositor.CreateVector3KeyFrameAnimation();
        var target = (float)(hovered ? scale : 1d);
        animation.InsertKeyFrame(1f, new Vector3(target, target, 1f));
        animation.Duration = TimeSpan.FromSeconds(seconds);
        visual.StartAnimation(nameof(Visual.Scale), animation);
        var action = FindStatusButton(element);
        if (action is not null)
        {
            var actionVisual = ElementCompositionPreview.GetElementVisual(action);
            var fade = actionVisual.Compositor.CreateScalarKeyFrameAnimation();
            fade.InsertKeyFrame(1f, hovered ? 1f : 0f);
            fade.Duration = TimeSpan.FromSeconds(seconds);
            actionVisual.StartAnimation(nameof(Visual.Opacity), fade);
            action.IsHitTestVisible = hovered;
        }
    }

    private static Button? FindStatusButton(DependencyObject root)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is Button { Tag: "ListStatusAction" } button)
                return button;
            var nested = FindStatusButton(child);
            if (nested is not null) return nested;
        }
        return null;
    }
}
