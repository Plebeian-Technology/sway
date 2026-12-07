declare namespace NodeJS {
    interface ProcessEnv {
        EXPO_PUBLIC_API_URL?: string;
        SENTRY_DSN_MOBILE?: string;
    }
}

declare module "*.css";
