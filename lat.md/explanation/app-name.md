---
lat:
  mode: explanation
---

# The app's name

The app is named `sway.vote` wherever a platform shows an app's name. The brand is Sway, and "Remember in November" is a message, never part of a name.

## Where the name appears

Four places show the app's name, and all four read `sway.vote`.

They are the web manifest's `name` and `short_name` in [[public/manifest.json]], the default page title and `og:title` from [[app/controllers/concerns/default_meta_taggable.rb#DefaultMetaTaggable#meta_title]], and the label under the app icon on iOS and Android ([[mobile-expo-config#The home-screen name is set apart from the Expo name]]).

A page that sets its own title, such as the bills list, keeps it; only the default is `sway.vote`. Copy inside the app still says Sway, the brand.

## Why the slogan is not part of the name

"Remember in November" is a get-out-the-vote phrase in wide use for decades, so readers take it as a reminder to vote, not as the name of one product.

As a message it says what it means: it is the sign-in headline and the default meta description. In the installed app's name it would read as a claim to a phrase no one can own.
