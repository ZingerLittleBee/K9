declare const K9_BUILD_VERSION: string | undefined;

export const K9_VERSION: string = typeof K9_BUILD_VERSION === "string" ? K9_BUILD_VERSION : "dev";
