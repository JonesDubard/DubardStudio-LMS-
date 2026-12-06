import { surfaceCard } from "@/lib/ui/styles";

type TenantSummaryTileProps = {
  label: string;
  value: string;
};

export function TenantSummaryTile({ label, value }: TenantSummaryTileProps) {
  return (
    <div className={`${surfaceCard} p-4 hover:shadow-lift`}>
      <div className="font-mono text-[10px] font-semibold uppercase tracking-[0.08em] text-slate-500">
        {label}
      </div>
      <div className="mt-2 text-2xl font-bold tracking-tight text-product-navy">{value}</div>
    </div>
  );
}
