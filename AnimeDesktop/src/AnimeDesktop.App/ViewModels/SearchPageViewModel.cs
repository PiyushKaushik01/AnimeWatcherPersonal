using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using AnimeDesktop_App.Configuration;
using AnimeDesktop_App.Services;

namespace AnimeDesktop_App.ViewModels;

public sealed class SearchPageViewModel : INotifyPropertyChanged
{
    private readonly AniListClient _client = new();
    private readonly AniListAccountService _account = new();
    private CancellationTokenSource? _searchCancellation;
    private string _query = string.Empty;
    private bool _isLoading;
    private string _message = string.Empty;

    public event PropertyChangedEventHandler? PropertyChanged;
    public ObservableCollection<AnimeCardViewModel> Results { get; } = [];

    public string Query { get => _query; set => SetProperty(ref _query, value); }
    public bool IsLoading { get => _isLoading; private set => SetProperty(ref _isLoading, value); }
    public string Message { get => _message; private set => SetProperty(ref _message, value); }
    public Visibility MessageVisibility => string.IsNullOrWhiteSpace(Message) ? Visibility.Collapsed : Visibility.Visible;

    public async Task SearchAsync(string? season = null, int? year = null, string? status = null,
        string? format = null, string sort = "POPULARITY_DESC", CancellationToken cancellationToken = default)
    {
        _searchCancellation?.Cancel();
        _searchCancellation?.Dispose();
        _searchCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        var token = _searchCancellation.Token;
        IsLoading = true;
        Message = string.Empty;
        try
        {
            var results = await _client.SearchAnimeAsync(Query, season, year, status, format, sort,
                accessToken: _account.GetAccessToken(), cancellationToken: token);
            Results.Clear();
            foreach (var result in results)
            {
                var entry = result.ListState;
                Results.Add(new AnimeCardViewModel(result.Media, entry?.Progress, entry?.EntryId, entry?.Status));
            }

            Message = Results.Count == 0 ? "No anime matched those filters." : string.Empty;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception)
        {
            Message = "AniList search is unavailable. Check your connection and try again.";
        }
        finally
        {
            if (!token.IsCancellationRequested)
            {
                IsLoading = false;
            }
        }
    }

    public async Task ChangeStatusAsync(AnimeCardViewModel card, string status)
    {
        var accessToken = _account.GetAccessToken();
        if (string.IsNullOrWhiteSpace(accessToken))
        {
            Message = "Link AniList in Settings to change list status.";
            return;
        }

        try
        {
            var saved = await _client.SaveListStatusAsync(accessToken, card.Id, card.ListEntryId, status);
            card.ApplyListState(saved);
            Message = string.Empty;
        }
        catch (Exception)
        {
            Message = "AniList could not update that list entry. Try again.";
        }
    }

    private void SetProperty<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
        if (propertyName == nameof(Message))
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(MessageVisibility)));
    }
}
