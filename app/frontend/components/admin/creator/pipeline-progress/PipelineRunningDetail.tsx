import FeatureInfo from "app/frontend/components/admin/creator/FeatureInfo";

interface IProps {
    currentBillExternalId: string | null;
    queued: string[];
}

const PipelineRunningDetail: React.FC<IProps> = ({ currentBillExternalId, queued }) => {
    return (
        <>
            {currentBillExternalId && (
                <div className="flex items-center gap-1.5 text-sm">
                    <span data-testid="pipeline-current-bill" className="font-semibold tabular-nums lining-nums">
                        Current bill: {currentBillExternalId}
                    </span>
                    <FeatureInfo note="pipeline.runningDetail" />
                </div>
            )}

            {queued.length > 0 && (
                <details className="text-sm">
                    <summary className="flex min-h-[44px] cursor-pointer items-center font-semibold">
                        Queue (<span className="tabular-nums lining-nums">{queued.length}</span> remaining)
                    </summary>
                    <ul data-testid="pipeline-queued-list" className="mt-2 flex flex-col gap-1 text-xs">
                        {queued.map((id) => (
                            <li key={id} className="tabular-nums lining-nums">
                                {id}
                            </li>
                        ))}
                    </ul>
                </details>
            )}
        </>
    );
};

export default PipelineRunningDetail;
