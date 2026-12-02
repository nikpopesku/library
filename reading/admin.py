from django.contrib import admin
from django.contrib.admin.options import IS_POPUP_VAR
from django.db.models import Count, F
from django.http import HttpResponseRedirect
from django.utils.html import format_html
from django.utils.http import url_has_allowed_host_and_scheme

from .forms import AuthorForm, BookForm, MovieForm
from .models import Actor, Author, Book, Language, Movie, Tag


def _thumbnail(image, noun, title):
    if not image:
        return "—"
    return format_html(
        (
            '<img src="{}" alt="{} for {}" '
            'style="width: 36px; height: 54px; object-fit: cover; border-radius: 4px;" />'
        ),
        image.url,
        noun,
        title,
    )


class ReturnToDashboardOnSaveMixin:
    def response_add(self, request, obj, post_url_continue=None):
        response = super().response_add(request, obj, post_url_continue)
        next_url = self._dashboard_return_url(request)
        return HttpResponseRedirect(next_url) if next_url else response

    def _dashboard_return_url(self, request):
        if not self._is_plain_save(request):
            return None
        next_url = request.GET.get("next", "")
        if url_has_allowed_host_and_scheme(next_url, {request.get_host()}, request.is_secure()):
            return next_url
        return None

    def _is_plain_save(self, request):
        return not ({"_continue", "_addanother", IS_POPUP_VAR} & request.POST.keys())


@admin.register(Book)
class BookAdmin(ReturnToDashboardOnSaveMixin, admin.ModelAdmin):
    form = BookForm
    list_display = (
        "cover_thumbnail",
        "title",
        "author",
        "language",
        "status",
        "finished_at",
        "rating",
    )
    list_filter = ("finished_at", "status", "language", "rating")
    search_fields = ("title", "author__name", "notes", "tags__name", "language__name")
    ordering = (F("finished_at").desc(nulls_last=True), "title")
    autocomplete_fields = ("author", "language", "tags")

    @admin.display(description="Cover")
    def cover_thumbnail(self, obj):
        return _thumbnail(obj.cover_image, "Cover", obj.title)


@admin.register(Movie)
class MovieAdmin(ReturnToDashboardOnSaveMixin, admin.ModelAdmin):
    form = MovieForm
    list_display = ("poster_thumbnail", "title", "release_year", "language", "watched_at", "rating")
    list_filter = ("release_year", "watched_at", "language", "rating")
    search_fields = ("title", "=release_year", "notes", "language__name", "actors__name")
    ordering = (F("watched_at").desc(nulls_last=True), "title")
    autocomplete_fields = ("language", "actors")

    @admin.display(description="Poster")
    def poster_thumbnail(self, obj):
        return _thumbnail(obj.poster, "Poster", obj.title)


@admin.register(Actor)
class ActorAdmin(admin.ModelAdmin):
    list_display = ("name",)
    search_fields = ("name",)
    ordering = ("name",)


@admin.register(Author)
class AuthorAdmin(admin.ModelAdmin):
    form = AuthorForm
    list_display = ("name", "book_count")
    search_fields = ("name",)
    ordering = ("name",)

    def get_queryset(self, request):
        return super().get_queryset(request).annotate(books_total=Count("books", distinct=True))

    @admin.display(description="Books", ordering="books_total")
    def book_count(self, obj):
        return obj.books_total


@admin.register(Tag)
class TagAdmin(admin.ModelAdmin):
    list_display = ("name", "book_count", "is_used")
    search_fields = ("name",)
    ordering = ("name",)

    def get_queryset(self, request):
        return super().get_queryset(request).annotate(books_total=Count("books", distinct=True))

    @admin.display(description="Books", ordering="books_total")
    def book_count(self, obj):
        return obj.books_total

    @admin.display(boolean=True, description="Used")
    def is_used(self, obj):
        return obj.books_total > 0


@admin.register(Language)
class LanguageAdmin(admin.ModelAdmin):
    list_display = ("name", "book_count", "movie_count")
    search_fields = ("name",)
    ordering = ("name",)

    def get_queryset(self, request):
        return (
            super()
            .get_queryset(request)
            .annotate(
                books_total=Count("books", distinct=True),
                movies_total=Count("movies", distinct=True),
            )
        )

    @admin.display(description="Books", ordering="books_total")
    def book_count(self, obj):
        return obj.books_total

    @admin.display(description="Movies", ordering="movies_total")
    def movie_count(self, obj):
        return obj.movies_total
