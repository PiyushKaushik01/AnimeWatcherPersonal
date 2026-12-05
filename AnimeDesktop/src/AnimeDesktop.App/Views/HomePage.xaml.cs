using System.Numerics;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using AnimeDesktop_App.ViewModels;

namespace AnimeDesktop_App.Views;

public sealed partial class HomePage : Page
{
    public HomePageViewModel ViewModel { get; } = new();
    private readonly DispatcherQueueTimer _featuredTimer;
    private bool _initialLoadStarted;
    private bool _heroPointerOver;

    public HomePage()
    {
        InitializeComponent();
        _featuredTimer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        _featuredTimer.Interval = TimeSpan.FromSeconds((double)App.Current.Resources["HeroAutoAdvanceSeconds"]);
        _featuredTimer.Tick += FeaturedTimer_Tick;
    }

    public Task RefreshFeedAsync() => ViewModel.LoadAsync();

    private async void Page_Loaded(object sender, RoutedEventArgs e)
    {
        if (!_initialLoadStarted)
        {
            _initialLoadStarted = true;
            await ViewModel.LoadAsync();
        }

        RestartFeaturedTimer();
    }

    private void Page_Unloaded(object sender, RoutedEventArgs e) => _featuredTimer.Stop();

    private async void RetryButton_Click(object sender, RoutedEventArgs e) =>
        await ViewModel.LoadAsync();

    private void PreviousFeatured_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.MoveFeatured(-1);
        RestartFeaturedTimer();
    }

    private void NextFeatured_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.MoveFeatured(1);
        RestartFeaturedTimer();
    }

    private void FeaturedDot_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: AnimeCardViewModel card })
        {
            ViewModel.SelectFeatured(card);
            RestartFeaturedTimer();
        }
    }

    private void Hero_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _heroPointerOver = true;
        _featuredTimer.Stop();
    }

    private void Hero_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        _heroPointerOver = false;
        RestartFeaturedTimer();
    }

    private void FeaturedTimer_Tick(DispatcherQueueTimer sender, object args)
    {
        if (!_heroPointerOver && ViewModel.AiringAnime.Count > 1)
        {
            ViewModel.MoveFeatured(1);
        }
    }

    private void RestartFeaturedTimer()
    {
        _featuredTimer.Stop();
        if (!_heroPointerOver && ViewModel.AiringAnime.Count > 1)
        {
            _featuredTimer.Start();
        }
    }

    private void FeaturedListButton_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.FeaturedCard is { } card && sender is Button button)
        {
            ShowStatusMenu(button, card);
        }
    }

    private void EditStatusButton_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button button && button.DataContext is AnimeCardViewModel card)
        {
            ShowStatusMenu(button, card);
        }
    }

    private void ShowStatusMenu(Button button, AnimeCardViewModel card)
    {
        var menu = new MenuFlyout();
        AddStatusOption(menu, card, "CURRENT", "Watching");
        AddStatusOption(menu, card, "COMPLETED", "Completed");
        AddStatusOption(menu, card, "PLANNING", "Plan to watch");
        AddStatusOption(menu, card, "PAUSED", "Paused");
        AddStatusOption(menu, card, "DROPPED", "Dropped");
        button.Flyout = menu;
        menu.ShowAt(button);
    }

    private void AddStatusOption(MenuFlyout menu, AnimeCardViewModel card, string status, string label)
    {
        var item = new MenuFlyoutItem
        {
            Text = label,
            Tag = (card, status)
        };
        item.Click += StatusMenuItem_Click;
        menu.Items.Add(item);
    }

    private async void StatusMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is MenuFlyoutItem { Tag: ValueTuple<AnimeCardViewModel, string> selection })
        {
            await ViewModel.ChangeStatusAsync(selection.Item1, selection.Item2);
        }
    }

    private void HomeScrollViewer_SizeChanged(object sender, SizeChangedEventArgs e) =>
        ViewModel.UpdateHeroHeight(e.NewSize.Height);

    private void Card_PointerEntered(object sender, PointerRoutedEventArgs e) =>
        AnimateCard(sender as UIElement, true);

    private void Card_PointerExited(object sender, PointerRoutedEventArgs e) =>
        AnimateCard(sender as UIElement, false);

    private static void AnimateCard(UIElement? element, bool isHovered)
    {
        if (element is not FrameworkElement frameworkElement)
        {
            return;
        }

        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.CenterPoint = new Vector3(
            (float)(frameworkElement.ActualWidth / 2),
            (float)(frameworkElement.ActualHeight / 2),
            0);

        var hoveredScale = (double)App.Current.Resources["PosterHoverScale"];
        var targetScale = (float)(isHovered ? hoveredScale : 1d);
        var animation = visual.Compositor.CreateVector3KeyFrameAnimation();
        animation.InsertKeyFrame(1f, new Vector3(targetScale, targetScale, 1f));
        var durationSeconds = (double)App.Current.Resources["PosterHoverDurationSeconds"];
        animation.Duration = TimeSpan.FromSeconds(durationSeconds);
        visual.StartAnimation(nameof(Visual.Scale), animation);

        var action = FindStatusButton(element);
        if (action is not null)
        {
            var actionVisual = ElementCompositionPreview.GetElementVisual(action);
            var opacity = actionVisual.Compositor.CreateScalarKeyFrameAnimation();
            opacity.InsertKeyFrame(1f, isHovered ? 1f : 0f);
            opacity.Duration = TimeSpan.FromSeconds(durationSeconds);
            actionVisual.StartAnimation(nameof(Visual.Opacity), opacity);
            action.IsHitTestVisible = isHovered;
        }
    }

    private static Button? FindStatusButton(DependencyObject root)
    {
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            var child = VisualTreeHelper.GetChild(root, index);
            if (child is Button { Tag: "ListStatusAction" } button)
            {
                return button;
            }

            var nested = FindStatusButton(child);
            if (nested is not null)
            {
                return nested;
            }
        }

        return null;
    }

}
