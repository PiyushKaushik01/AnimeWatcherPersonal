using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using AnimeDesktop_App.Configuration;
using AnimeDesktop_App.Services;

namespace AnimeDesktop_App.ViewModels;

public sealed class HomePageViewModel : INotifyPropertyChanged
{
    private static readonly Regex MarkupRegex = new("<[^>]+>", RegexOptions.Compiled);
    private static readonly Regex WhitespaceRegex = new("\\s+", RegexOptions.Compiled);

    private readonly AniListClient _client = new();
    private readonly AniListAccountService _accountService = new();
    private bool _requestRunning;
    private bool _isLoading;
    private string _accountName = new AniListAccountService().LinkedUserName ?? AppSettings.AniListUserName;
    private string _featuredTitle = "Loading AniList…";
    private string _featuredNativeTitle = string.Empty;
    private string _featuredSynopsis = "Fetching your current list and AniList trends.";
    private string _featuredMetadata = string.Empty;
    private ImageSource? _featuredBanner;
    private ImageSource? _featuredPoster;
    private int _featuredIndex;
    private double _heroHeight = 400;
    private string _errorMessage = string.Empty;
    private string _statusMessage = string.Empty;

    public HomePageViewModel()
    {
        IsLoading = true;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public ObservableCollection<AnimeCardViewModel> CurrentlyWatching { get; } = [];

    public ObservableCollection<AnimeCardViewModel> AiringAnime { get; } = [];

    public ObservableCollection<AnimeCardViewModel> TrendingAnime { get; } = [];

    public ObservableCollection<AnimeCardViewModel> PopularAnime { get; } = [];

    public ObservableCollection<AnimeCardViewModel> SeasonalAnime { get; } = [];

    public AnimeCardViewModel? FeaturedCard { get; private set; }

    public string CurrentSeasonLabel => GetCurrentSeasonLabel();

    public string AccountName
    {
        get => _accountName;
        private set => SetProperty(ref _accountName, value);
    }

    public string AccountSummary => $"ANILIST · {AccountName.ToUpperInvariant()}";

    public bool HasLinkedAccount => _accountService.IsLinked;

    public string StatusMessage
    {
        get => _statusMessage;
        private set
        {
            if (SetProperty(ref _statusMessage, value))
            {
                OnPropertyChanged(nameof(StatusMessageVisibility));
            }
        }
    }

    public Visibility StatusMessageVisibility => string.IsNullOrWhiteSpace(StatusMessage)
        ? Visibility.Collapsed
        : Visibility.Visible;

    public string FeaturedTitle
    {
        get => _featuredTitle;
        private set => SetProperty(ref _featuredTitle, value);
    }

    public string FeaturedNativeTitle
    {
        get => _featuredNativeTitle;
        private set => SetProperty(ref _featuredNativeTitle, value);
    }

    public string FeaturedSynopsis
    {
        get => _featuredSynopsis;
        private set => SetProperty(ref _featuredSynopsis, value);
    }

    public string FeaturedMetadata
    {
        get => _featuredMetadata;
        private set => SetProperty(ref _featuredMetadata, value);
    }

    public ImageSource? FeaturedBanner
    {
        get => _featuredBanner;
        private set => SetProperty(ref _featuredBanner, value);
    }

    public ImageSource? FeaturedPoster
    {
        get => _featuredPoster;
        private set => SetProperty(ref _featuredPoster, value);
    }

    public string FeaturedIndexLabel => AiringAnime.Count == 0
        ? "NO CURRENTLY AIRING TITLES"
        : $"TOP 10 AIRING  ·  {_featuredIndex + 1:00} / {AiringAnime.Count:00}";

    public string FeaturedListButtonLabel => FeaturedCard?.IsInList == true ? "Edit My List" : "Add to My List";

    public string FeaturedListButtonGlyph => FeaturedCard?.ListActionGlyph ?? "\uE710";

    public double HeroHeight
    {
        get => _heroHeight;
        private set => SetProperty(ref _heroHeight, value);
    }

    public void UpdateHeroHeight(double viewportHeight)
    {
        if (viewportHeight <= 0)
        {
            return;
        }

        var minimum = (double)App.Current.Resources["HomeHeroMinHeight"];
        var maximum = (double)App.Current.Resources["HomeHeroMaxHeight"];
        var proportion = (double)App.Current.Resources["HomeHeroViewportRatio"];
        HeroHeight = Math.Clamp(viewportHeight * proportion, minimum, maximum);
    }

    public bool IsLoading
    {
        get => _isLoading;
        private set
        {
            if (!SetProperty(ref _isLoading, value))
            {
                return;
            }

            OnPropertyChanged(nameof(LoadingVisibility));
            OnPropertyChanged(nameof(CurrentEmptyVisibility));
            OnPropertyChanged(nameof(CurrentItemsVisibility));
            OnPropertyChanged(nameof(TrendingEmptyVisibility));
            OnPropertyChanged(nameof(TrendingItemsVisibility));
            OnPropertyChanged(nameof(PopularEmptyVisibility));
            OnPropertyChanged(nameof(PopularItemsVisibility));
            OnPropertyChanged(nameof(SeasonalEmptyVisibility));
            OnPropertyChanged(nameof(SeasonalItemsVisibility));
            OnPropertyChanged(nameof(ErrorVisibility));
            OnPropertyChanged(nameof(RetryVisibility));
        }
    }

    public string ErrorMessage
    {
        get => _errorMessage;
        private set
        {
            if (!SetProperty(ref _errorMessage, value))
            {
                return;
            }

            OnPropertyChanged(nameof(ErrorVisibility));
            OnPropertyChanged(nameof(RetryVisibility));
        }
    }

    public Visibility LoadingVisibility => IsLoading ? Visibility.Visible : Visibility.Collapsed;

    public Visibility CurrentEmptyVisibility =>
        !IsLoading && string.IsNullOrEmpty(ErrorMessage) && CurrentlyWatching.Count == 0
            ? Visibility.Visible
            : Visibility.Collapsed;

    public Visibility CurrentItemsVisibility =>
        !IsLoading && CurrentlyWatching.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

    public Visibility TrendingEmptyVisibility =>
        !IsLoading && string.IsNullOrEmpty(ErrorMessage) && TrendingAnime.Count == 0
            ? Visibility.Visible
            : Visibility.Collapsed;

    public Visibility TrendingItemsVisibility =>
        !IsLoading && TrendingAnime.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

    public Visibility PopularEmptyVisibility =>
        !IsLoading && string.IsNullOrEmpty(ErrorMessage) && PopularAnime.Count == 0
            ? Visibility.Visible
            : Visibility.Collapsed;

    public Visibility PopularItemsVisibility =>
        !IsLoading && PopularAnime.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

    public Visibility SeasonalEmptyVisibility =>
        !IsLoading && string.IsNullOrEmpty(ErrorMessage) && SeasonalAnime.Count == 0
            ? Visibility.Visible
            : Visibility.Collapsed;

    public Visibility SeasonalItemsVisibility =>
        !IsLoading && SeasonalAnime.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

    public Visibility ErrorVisibility =>
        !IsLoading && !string.IsNullOrEmpty(ErrorMessage) ? Visibility.Visible : Visibility.Collapsed;

    public Visibility RetryVisibility => ErrorVisibility;

    public async Task LoadAsync(CancellationToken cancellationToken = default)
    {
        if (_requestRunning)
        {
            return;
        }

        _requestRunning = true;
        IsLoading = true;
        ErrorMessage = string.Empty;

        try
        {
            var accessToken = _accountService.GetAccessToken();
            var userName = _accountService.LinkedUserName ?? AppSettings.AniListUserName;
            var feed = await _client.GetHomeFeedAsync(userName, accessToken, cancellationToken);
            AccountName = feed.UserName;
            OnPropertyChanged(nameof(AccountSummary));

            CurrentlyWatching.Clear();
            foreach (var entry in feed.CurrentlyWatching.Take(12))
            {
                CurrentlyWatching.Add(new AnimeCardViewModel(entry.Media, entry.Progress, entry.EntryId, entry.Status));
            }

            var listStates = feed.ListStates.ToDictionary(state => state.MediaId);

            AiringAnime.Clear();
            foreach (var (media, index) in feed.CurrentlyAiring.Take(10).Select((media, index) => (media, index)))
            {
                var card = CreateCard(media, listStates);
                card.SetRank(index + 1);
                AiringAnime.Add(card);
            }

            TrendingAnime.Clear();
            foreach (var media in feed.Trending)
            {
                TrendingAnime.Add(CreateCard(media, listStates));
            }

            PopularAnime.Clear();
            foreach (var media in feed.Popular)
            {
                PopularAnime.Add(CreateCard(media, listStates));
            }

            SeasonalAnime.Clear();
            foreach (var media in feed.Seasonal)
            {
                SeasonalAnime.Add(CreateCard(media, listStates));
            }

            if (AiringAnime.Count == 0)
            {
                FeaturedTitle = "No anime is airing right now.";
                FeaturedNativeTitle = string.Empty;
                FeaturedSynopsis = string.Empty;
                FeaturedMetadata = string.Empty;
                FeaturedBanner = null;
                FeaturedPoster = null;
                FeaturedCard = null;
                OnPropertyChanged(nameof(FeaturedIndexLabel));
                return;
            }

            SetFeatured(AiringAnime[0], 0);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            ErrorMessage = "The AniList request was cancelled.";
        }
        catch (Exception exception)
        {
            Debug.WriteLine($"AniList home feed failed: {exception}");
            ErrorMessage = "AniList could not load right now. Check your connection and retry.";
        }
        finally
        {
            _requestRunning = false;
            IsLoading = false;
        }
    }

    public void MoveFeatured(int direction)
    {
        if (AiringAnime.Count == 0) return;
        var next = (_featuredIndex + direction + AiringAnime.Count) % AiringAnime.Count;
        SetFeatured(AiringAnime[next], next);
    }

    public void SelectFeatured(AnimeCardViewModel card)
    {
        var index = AiringAnime.IndexOf(card);
        if (index >= 0) SetFeatured(card, index);
    }

    private void SetFeatured(AnimeCardViewModel card, int index)
    {
        FeaturedCard?.SetFeatured(false);
        card.SetFeatured(true);
        _featuredIndex = index;
        FeaturedCard = card;
        OnPropertyChanged(nameof(FeaturedCard));
        OnPropertyChanged(nameof(FeaturedListButtonLabel));
        OnPropertyChanged(nameof(FeaturedListButtonGlyph));
        OnPropertyChanged(nameof(FeaturedIndexLabel));
        FeaturedTitle = card.Media.Title.Display;
        FeaturedNativeTitle = card.Media.Title.Secondary;
        FeaturedSynopsis = FormatSynopsis(card.Media.Description);
        FeaturedMetadata = FormatMetadata(card.Media);
        FeaturedBanner = CreateImageSource(card.Media.BannerImageUrl) ?? card.CoverImage;
        FeaturedPoster = card.CoverImage;
    }

    public async Task ChangeStatusAsync(AnimeCardViewModel card, string status, CancellationToken cancellationToken = default)
    {
        var accessToken = _accountService.GetAccessToken();
        if (string.IsNullOrWhiteSpace(accessToken))
        {
            StatusMessage = "Link AniList in Settings to change list status.";
            return;
        }

        StatusMessage = string.Empty;
        try
        {
            var saved = await _client.SaveListStatusAsync(
                accessToken,
                card.Id,
                card.ListEntryId,
                status,
                cancellationToken);
            card.ApplyListState(saved);
            if (ReferenceEquals(card, FeaturedCard))
            {
                OnPropertyChanged(nameof(FeaturedListButtonLabel));
                OnPropertyChanged(nameof(FeaturedListButtonGlyph));
            }

            var currentEntry = CurrentlyWatching.FirstOrDefault(entry => entry.Id == card.Id);
            if (status != "CURRENT" && currentEntry is not null)
            {
                CurrentlyWatching.Remove(currentEntry);
            }
            else if (status == "CURRENT" && currentEntry is null)
            {
                CurrentlyWatching.Insert(0, new AnimeCardViewModel(card.Media, saved.Progress, saved.EntryId, saved.Status));
            }
        }
        catch (Exception exception)
        {
            Debug.WriteLine($"AniList list update failed: {exception}");
            StatusMessage = "AniList could not update that list entry. Try again.";
        }
    }

    private static AnimeCardViewModel CreateCard(
        AniListMedia media,
        IReadOnlyDictionary<int, AniListListState> listStates)
    {
        return listStates.TryGetValue(media.Id, out var state)
            ? new AnimeCardViewModel(media, state.Progress, state.EntryId, state.Status)
            : new AnimeCardViewModel(media);
    }

    private static string FormatSynopsis(string? synopsis)
    {
        if (string.IsNullOrWhiteSpace(synopsis))
        {
            return "Trending now on AniList.";
        }

        var plainText = WebUtility.HtmlDecode(MarkupRegex.Replace(synopsis, " "));
        var normalized = WhitespaceRegex.Replace(plainText, " ").Trim();
        return normalized.Length <= 250 ? normalized : $"{normalized[..247].TrimEnd()}…";
    }

    private static string FormatMetadata(AniListMedia media)
    {
        var parts = new List<string>();
        if (media.AverageScore is int score)
        {
            parts.Add($"ANILIST SCORE {(score / 10d).ToString("0.0", CultureInfo.InvariantCulture)}");
        }

        if (!string.IsNullOrWhiteSpace(media.Format))
        {
            parts.Add(media.Format.Replace('_', ' '));
        }

        if (!string.IsNullOrWhiteSpace(media.Season) && media.SeasonYear is int year)
        {
            parts.Add($"{media.Season} {year}".ToUpperInvariant());
        }
        else if (media.SeasonYear is int seasonYear)
        {
            parts.Add(seasonYear.ToString(CultureInfo.InvariantCulture));
        }

        return string.Join("   ·   ", parts);
    }

    private static string GetCurrentSeasonLabel()
    {
        var now = DateTime.UtcNow;
        var season = now.Month switch
        {
            <= 3 => "WINTER",
            <= 6 => "SPRING",
            <= 9 => "SUMMER",
            _ => "FALL"
        };

        return $"{season} {now.Year}";
    }

    internal static ImageSource? CreateImageSource(string? imageUrl)
    {
        if (!Uri.TryCreate(imageUrl, UriKind.Absolute, out var uri)
            || (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp))
        {
            return null;
        }

        return new BitmapImage(uri);
    }

    private bool SetProperty<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
        {
            return false;
        }

        field = value;
        OnPropertyChanged(propertyName);
        return true;
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}

public sealed class AnimeCardViewModel : INotifyPropertyChanged
{
    private int? _listEntryId;
    private string _listStatus;
    private int? _progress;
    private int _rank;
    private bool _isFeatured;

    public AnimeCardViewModel(AniListMedia media, int? progress = null, int? listEntryId = null, string? status = null)
    {
        Media = media;
        Id = media.Id;
        Title = media.Title.Display;
        CoverImage = HomePageViewModel.CreateImageSource(media.CoverImageUrl);
        ScoreLabel = media.AverageScore is int score
            ? $"★ {(score / 10d).ToString("0.0", CultureInfo.InvariantCulture)}"
            : string.Empty;
        _progress = progress;
        _listEntryId = listEntryId;
        _listStatus = status ?? string.Empty;
        Metadata = FormatCardMetadata(media);
        ProgressPercent = progress is > 0 && media.Episodes is > 0
            ? Math.Clamp(progress.Value / (double)media.Episodes.Value * 100, 0, 100)
            : 0;
        ProgressVisibility = progress is > 0 && media.Episodes is > 0
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public AniListMedia Media { get; }

    public int Id { get; }

    public string Title { get; }

    public ImageSource? CoverImage { get; }

    public string ScoreLabel { get; }

    public string ProgressLabel => FormatProgress(_progress, Media.Episodes);

    public int? ListEntryId => _listEntryId;

    public string ListStatus => FormatStatus(_listStatus);

    public Visibility ListStatusVisibility => IsInList ? Visibility.Visible : Visibility.Collapsed;

    public string ListActionGlyph => IsInList ? "\uE70F" : "\uE710";

    public string RankLabel => _rank > 0 ? $"{_rank:00}" : string.Empty;

    public Visibility FeaturedThumbVisibility => _isFeatured ? Visibility.Visible : Visibility.Collapsed;

    public double DotWidth => _isFeatured
        ? (double)App.Current.Resources["HeroDotActiveWidth"]
        : (double)App.Current.Resources["HeroDotInactiveWidth"];

    public double DotOpacity => _isFeatured ? 1 : 0.44;

    public string ListStatusKey => _listStatus;

    public bool IsInList => _listEntryId.HasValue;

    public string Metadata { get; }

    public double ProgressPercent { get; }

    public Visibility ProgressVisibility { get; }

    public void ApplyListState(AniListListState state)
    {
        _listEntryId = state.EntryId;
        _listStatus = state.Status;
        _progress = state.Progress;
        OnPropertyChanged(nameof(ListEntryId));
        OnPropertyChanged(nameof(ListStatus));
        OnPropertyChanged(nameof(ListStatusKey));
        OnPropertyChanged(nameof(IsInList));
        OnPropertyChanged(nameof(ListStatusVisibility));
        OnPropertyChanged(nameof(ListActionGlyph));
        OnPropertyChanged(nameof(ProgressLabel));
    }

    public void SetRank(int rank)
    {
        _rank = rank;
        OnPropertyChanged(nameof(RankLabel));
    }

    public void SetFeatured(bool isFeatured)
    {
        if (_isFeatured == isFeatured) return;
        _isFeatured = isFeatured;
        OnPropertyChanged(nameof(FeaturedThumbVisibility));
        OnPropertyChanged(nameof(DotWidth));
        OnPropertyChanged(nameof(DotOpacity));
    }

    private static string FormatProgress(int? progress, int? episodes)
    {
        if (progress is null or 0)
        {
            return "NOT STARTED";
        }

        return episodes is int total
            ? $"EP {progress} / {total}"
            : $"EP {progress}";
    }

    private static string FormatCardMetadata(AniListMedia media)
    {
        var parts = new List<string>();
        if (media.AverageScore is int score)
        {
            parts.Add((score / 10d).ToString("0.0", CultureInfo.InvariantCulture));
        }

        if (!string.IsNullOrWhiteSpace(media.Format))
        {
            parts.Add(media.Format.Replace('_', ' '));
        }

        if (media.SeasonYear is int year)
        {
            parts.Add(year.ToString(CultureInfo.InvariantCulture));
        }

        return string.Join("   ·   ", parts).ToUpperInvariant();
    }

    private static string FormatStatus(string status) => status switch
    {
        "CURRENT" => "WATCHING",
        "COMPLETED" => "COMPLETED",
        "PLANNING" => "PLANNING",
        "PAUSED" => "PAUSED",
        "DROPPED" => "DROPPED",
        _ => "ADD TO LIST"
    };

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}
