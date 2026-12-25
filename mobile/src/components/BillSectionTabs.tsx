// @lat: [[mobile-bill-surface-components-design#BillSectionTabs]]
import React from "react";
import { View } from "react-native";
import { SegmentedControl } from "./ui/SegmentedControl";

interface IProps {
    bill: React.ReactNode;
    votes: React.ReactNode;
    summaries: React.ReactNode;
    selectedIndex: number;
    onChange: (index: number) => void;
    testID?: string;
}

const BillSectionTabs: React.FC<IProps> = ({ bill, votes, summaries, selectedIndex, onChange, testID }) => {
    return (
        <View testID={testID}>
            <SegmentedControl
                segments={["Bill", "Votes", "Summaries"]}
                segmentTestIDs={["tab-bill", "tab-votes", "tab-summaries"]}
                selectedIndex={selectedIndex}
                onChange={onChange}
                variant="joined"
                testID="broadside-tab-strip"
                accessibilityLabel="Bill sections"
            />
            {[bill, votes, summaries][selectedIndex]}
        </View>
    );
};

export default BillSectionTabs;
