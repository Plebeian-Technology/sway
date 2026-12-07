import * as fs from "fs";
import * as path from "path";

const FLAGS_DIR = path.resolve(__dirname, "../../../public/images/flags");

describe("locale flag SVGs", () => {
    const flagFiles = fs.readdirSync(FLAGS_DIR).filter((name) => name.endsWith(".svg"));

    it("has at least one flag SVG to check", () => {
        expect(flagFiles.length).toBeGreaterThan(0);
    });

    it.each(flagFiles)("%s declares a numeric viewBox so react-native-svg scales it to fit", (filename) => {
        const xml = fs.readFileSync(path.join(FLAGS_DIR, filename), "utf8");
        const svgOpenTag = xml.match(/<svg\b[^>]*>/i)?.[0];
        expect(svgOpenTag).toBeDefined();
        expect(svgOpenTag).toMatch(
            /\bviewBox=["']\s*-?\d+(?:\.\d+)?[\s,]+-?\d+(?:\.\d+)?[\s,]+\d+(?:\.\d+)?[\s,]+\d+(?:\.\d+)?\s*["']/,
        );
    });
});
