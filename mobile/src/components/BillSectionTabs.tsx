// @lat: [[mobile-bill-surface-components-design#BillSectionTabs]]
import React, { useState } from "react";
import { View } from "react-native";
import { SegmentedControl } from "./ui/SegmentedControl";

interface IProps {
    bill: React.ReactNode;
    votes: React.ReactNode;
    summaries: React.ReactNode;
    testID?: string;
}

const BillSectionTabs: React.FC<IProps> = ({ bill, votes, summaries, testID }) => {
    const [activeIndex, setActiveIndex] = useState(0);
    return (
        <View testID={testID}>
            <SegmentedControl
                segments={["Bill", "Votes", "Summaries"]}
                segmentTestIDs={["tab-bill", "tab-votes", "tab-summaries"]}
                selectedIndex={activeIndex}
                onChange={setActiveIndex}
                variant="joined"
                testID="broadside-tab-strip"
                accessibilityLabel="Bill sections"
            />
            {[bill, votes, summaries][activeIndex]}
        </View>
    );
};

export default BillSectionTabs;
