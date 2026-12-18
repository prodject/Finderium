# Finderium website

Static GitHub Pages site. No package installation or build framework is needed.

```sh
./scripts/build-site.sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory _site
```

Open <http://127.0.0.1:8765>. The build copies the original screenshots from
`Illustration/` and the app icon from `icon/`; these assets are not duplicated in
source control. `_site/` is generated and ignored by Git.

Pushes to `main` that change the site, screenshots, icon, build script, or Pages
workflow publish the site through GitHub Actions. You can also run **Publish
website** manually in the Actions tab.

The site reads the public GitHub latest-release API when opened. It links to the
matching DMG when available, otherwise to the release page. With no releases yet,
it links to the repository's Releases page. A failed API call retains the stable
`releases/latest` link. No credentials or analytics are used.
