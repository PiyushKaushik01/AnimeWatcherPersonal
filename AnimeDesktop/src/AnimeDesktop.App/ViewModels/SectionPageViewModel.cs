using AnimeDesktop_App.Models;

namespace AnimeDesktop_App.ViewModels;

public sealed class SectionPageViewModel
{
    public SectionPageViewModel(AppSection section)
    {
        (Title, Eyebrow, Description, Mark) = section switch
        {
            AppSection.Discover => ("Discover", "FIND YOUR NEXT STORY", "A focused space for exploring anime.", "D"),
            AppSection.MyList => ("My List", "YOUR PERSONAL LIBRARY", "The anime you choose to keep close.", "L"),
            AppSection.Manga => ("Manga", "READING ROOM", "A separate place for your manga reading.", "M"),
            AppSection.History => ("History", "RECENTLY WATCHED", "Pick up where your last session left off.", "H"),
            AppSection.Settings => ("Settings", "MAKE IT YOURS", "Small choices for a more personal screen.", "S"),
            _ => ("Home", "YOUR PERSONAL ANIME DESK", "A calmer place for the stories you follow.", "M")
        };
    }

    public string Title { get; }

    public string Eyebrow { get; }

    public string Description { get; }

    public string Mark { get; }
}
