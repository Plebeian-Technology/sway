// @lat: [[mobile-expo-config#The Expo config file and the mobile type check#What the mobile test environment has to stand in for]]
"use strict";

const rnResolver = require("@react-native/jest-preset/jest/resolver");

const REANIMATED_WEB_ONLY_IN_JEST = new Set([
    "initializers",
    "mutables",
    "mappers",
    "ConfigHelper",
    "UpdateLayoutAnimations",
    "useAnimatedRef",
    "useAnimatedStyle",
    "WorkletEventHandler",
    "JSPropsUpdater",
    "updateProps",
    "util",
    "css/component/AnimatedComponent",
]);

const tailAfterLastNodeModules = (basedir) => {
    const normalized = basedir.replace(/\\/g, "/");
    const idx = normalized.lastIndexOf("/node_modules/");
    return idx === -1 ? normalized : normalized.slice(idx + "/node_modules/".length);
};

module.exports = (request, options) => {
    const pkgPath = tailAfterLastNodeModules(options.basedir);
    const inReanimated = pkgPath === "react-native-reanimated" || pkgPath.startsWith("react-native-reanimated/");
    const inWorklets = pkgPath === "react-native-worklets" || pkgPath.startsWith("react-native-worklets/");

    const stripNative = () => ({
        ...options,
        extensions: options.extensions?.filter((ext) => !ext.includes("native")),
    });

    if (inReanimated && request.startsWith(".")) {
        const basename = request.split("/").pop();
        const isWebOnly = [...REANIMATED_WEB_ONLY_IN_JEST].some((entry) =>
            entry.includes("/") ? request.endsWith(entry) : basename === entry,
        );
        if (isWebOnly) {
            return rnResolver(request, stripNative());
        }
    }

    if (inWorklets || request === "react-native-worklets" || request.startsWith("react-native-worklets/")) {
        return rnResolver(request, stripNative());
    }

    return rnResolver(request, options);
};
