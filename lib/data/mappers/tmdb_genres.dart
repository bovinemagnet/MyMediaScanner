/// Names for the genre IDs in TMDB's search, find and trending results.
///
/// Covers both of TMDB's lists, as IDs on both have the same name:
/// https://developer.themoviedb.org/reference/genre-movie-list and
/// https://developer.themoviedb.org/reference/genre-tv-list.
///
/// Genres are matched by exact name, so TMDB's combined TV genres are
/// split into the names used for films and by other sources.
const Map<int, List<String>> _tmdbGenreNames = {
  12: ['Adventure'],
  14: ['Fantasy'],
  16: ['Animation'],
  18: ['Drama'],
  27: ['Horror'],
  28: ['Action'],
  35: ['Comedy'],
  36: ['History'],
  37: ['Western'],
  53: ['Thriller'],
  80: ['Crime'],
  99: ['Documentary'],
  878: ['Science Fiction'],
  9648: ['Mystery'],
  10402: ['Music'],
  10749: ['Romance'],
  10751: ['Family'],
  10752: ['War'],
  10759: ['Action', 'Adventure'], // Action & Adventure
  10762: ['Kids'],
  10763: ['News'],
  10764: ['Reality'],
  10765: ['Science Fiction', 'Fantasy'], // Sci-Fi & Fantasy
  10766: ['Soap'],
  10767: ['Talk'],
  10768: ['War', 'Politics'], // War & Politics
  10770: ['TV Movie'],
};

/// The distinct genre names for [ids], in order. Unknown IDs are skipped.
List<String> tmdbGenreNames(List<int>? ids) => {
      for (final id in ids ?? const <int>[]) ...?_tmdbGenreNames[id],
    }.toList();
