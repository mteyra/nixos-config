{ ... }:

# Firefox: hardware video decoding, less disk wear, and the same add-ons.

{
  programs.firefox = {
    enable = true;

    # AV1 is disabled so YouTube & co. serve VP9/H.264, which the GPU decodes;
    # AV1 would otherwise be decoded in software.
    # preferencesStatus = "default": you can still flip any of these in about:config.
    preferencesStatus = "default";
    preferences = {
      "media.ffmpeg.vaapi.enabled" = true;
      "media.hardware-video-decoding.enabled" = true;
      "media.av1.enabled" = false;
      # Stop Firefox from writing 11+ GiB/day to the SSD (measured on the X1):
      # cache HTTP assets in RAM (up to 512 MiB) and checkpoint the session
      # every 60 s instead of 15 s.
      "browser.cache.disk.enable" = false;
      "browser.cache.memory.enable" = true;
      "browser.cache.memory.capacity" = 524288;
      "browser.sessionstore.interval" = 60000;
    };

    # Add-ons installed automatically on first start (from addons.mozilla.org).
    # "normal_installed": they can be disabled, but not removed while listed here.
    policies.ExtensionSettings =
      let
        amo = id: {
          install_url = "https://addons.mozilla.org/firefox/downloads/latest/${id}/latest.xpi";
          installation_mode = "normal_installed";
        };
      in
      {
        "{22b0eca1-8c02-4c0d-a5d7-6604ddd9836e}" = amo "{22b0eca1-8c02-4c0d-a5d7-6604ddd9836e}"; # Dark space (theme)
        "uBlock0@raymondhill.net" = amo "uBlock0@raymondhill.net"; # uBlock Origin
        "myallychou@gmail.com" = amo "myallychou@gmail.com"; # Unhook (YouTube without recommendations)
        "@forest-firefox-addon" = amo "@forest-firefox-addon"; # Forest: stay focused
        "{a8cf72f7-09b7-4cd4-9aaa-7a023bf09916}" = amo "{a8cf72f7-09b7-4cd4-9aaa-7a023bf09916}"; # Time Tracker
        "jid1-93CWPmRbVPjRQA@jetpack" = amo "jid1-93CWPmRbVPjRQA@jetpack"; # Honey
      };
  };
}
