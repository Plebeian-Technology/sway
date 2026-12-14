import PasskeyPanel from "app/frontend/components/auth/PasskeyPanel";
import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";

const steps = [
    ["Find a bill", "Explore legislation in your city, your state, or Congress."],
    ["Cast your vote", "Read the summary and vote For or Against the bill."],
    ["Compare votes", "See where your representatives agreed with you and where they differed."],
];

// @lat: [[home-layout-theme-concepts#ProtocolHomeLayout]]
const ProtocolHomeLayout: React.FC = () => {
    const { headline, paragraph } = PARITY_COPY.auth.hero;
    const lastWord = headline.lastIndexOf(" ") + 1;

    return (
        <div className="space-y-10 py-4 sm:space-y-16 sm:py-8">
            <section className="grid items-center gap-8 lg:grid-cols-12 lg:gap-12">
                <div className="lg:col-span-7">
                    <h1 className="text-[clamp(2rem,8.5vw,4.75rem)] leading-[1.1] font-black tracking-[-0.01em]">
                        {headline.slice(0, lastWord)}
                        <span className="inline-block bg-accent px-[0.08em] text-accent-foreground">
                            {headline.slice(lastWord)}
                        </span>
                    </h1>
                    <p className="mt-6 max-w-[44ch] text-lg leading-relaxed text-pretty">{paragraph}</p>
                </div>
                <div className="min-w-0 lg:col-span-5">
                    <PasskeyPanel />
                </div>
            </section>
            <ol aria-label="How Sway works" className="grid gap-6 md:grid-cols-3 md:gap-10">
                {steps.map(([title, description], index) => (
                    <li key={title} className="border-t-neo border-foreground pt-4">
                        <h2 className="flex items-baseline gap-3 text-xl font-black">
                            <span aria-hidden="true" className="font-mono text-sm text-info">
                                0{index + 1}
                            </span>
                            {title}
                        </h2>
                        <p className="mt-2 leading-relaxed text-muted-foreground">{description}</p>
                    </li>
                ))}
            </ol>
        </div>
    );
};

export default ProtocolHomeLayout;
