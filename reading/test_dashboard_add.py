from urllib.parse import quote

from django.contrib.auth import get_user_model
from django.test import TestCase
from django.urls import reverse

from .models import Book, BookStatus, Movie

SECTIONS = (
    {
        "name": "books",
        "list_url": "/?status=read",
        "add_url_name": "admin:books_book_add",
        "changelist_url_name": "admin:books_book_changelist",
        "label": "Add book",
        "model": Book,
        "post_data": {"title": "Dune", "status": BookStatus.READ},
    },
    {
        "name": "movies",
        "list_url": "/movies/?sort=title",
        "add_url_name": "admin:books_movie_add",
        "changelist_url_name": "admin:books_movie_changelist",
        "label": "Add movie",
        "model": Movie,
        "post_data": {"title": "Stalker"},
    },
)


def _add_url(section, next_url):
    return f"{reverse(section['add_url_name'])}?next={quote(next_url, safe='/')}"


class DashboardAddButtonTests(TestCase):
    def test_hidden_from_anonymous_visitors(self):
        for section in SECTIONS:
            with self.subTest(section=section["name"]):
                response = self.client.get(section["list_url"])
                self.assertNotContains(response, section["label"])

    def test_hidden_from_logged_in_non_staff_users(self):
        user = get_user_model().objects.create_user(username="reader", password="test-only-pw")
        self.client.force_login(user)
        for section in SECTIONS:
            with self.subTest(section=section["name"]):
                response = self.client.get(section["list_url"])
                self.assertNotContains(response, section["label"])

    def test_shown_to_admins_linking_to_admin_add_with_return_url(self):
        admin_user = get_user_model().objects.create_superuser(
            username="admin", email="a@example.invalid", password="test-only-pw"
        )
        self.client.force_login(admin_user)
        for section in SECTIONS:
            with self.subTest(section=section["name"]):
                response = self.client.get(section["list_url"])
                expected_href = _add_url(section, section["list_url"]).replace("&", "&amp;")
                self.assertContains(response, f'href="{expected_href}">{section["label"]}</a>')


class AdminAddReturnsToDashboardTests(TestCase):
    def setUp(self):
        admin_user = get_user_model().objects.create_superuser(
            username="admin", email="a@example.invalid", password="test-only-pw"
        )
        self.client.force_login(admin_user)

    def _post_add(self, section, next_url, button="_save"):
        data = {**section["post_data"], button: "1"}
        return self.client.post(_add_url(section, next_url), data)

    def test_plain_save_redirects_back_to_the_dashboard(self):
        for section in SECTIONS:
            with self.subTest(section=section["name"]):
                response = self._post_add(section, section["list_url"])
                self.assertRedirects(response, section["list_url"], fetch_redirect_response=False)
                self.assertTrue(
                    section["model"].objects.filter(title=section["post_data"]["title"]).exists()
                )

    def test_offsite_next_falls_back_to_the_admin_changelist(self):
        for section in SECTIONS:
            with self.subTest(section=section["name"]):
                response = self._post_add(section, "https://evil.example/")
                self.assertRedirects(
                    response,
                    reverse(section["changelist_url_name"]),
                    fetch_redirect_response=False,
                )

    def test_save_and_add_another_stays_in_admin(self):
        for section in SECTIONS:
            with self.subTest(section=section["name"]):
                response = self._post_add(section, section["list_url"], button="_addanother")
                self.assertEqual(response.status_code, 302)
                self.assertTrue(response.url.startswith(reverse(section["add_url_name"])))
