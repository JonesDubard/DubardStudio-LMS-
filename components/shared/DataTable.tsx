import type { ReactNode } from "react";
import { surfaceCard } from "@/lib/ui/styles";

export type DataTableColumn = {
  key: string;
  header: string;
  className?: string;
};

export type DataTableCell = ReactNode;

export type DataTableRow = {
  id: string;
  cells: DataTableCell[];
};

type DataTableProps = {
  columns: DataTableColumn[];
  rows: DataTableRow[];
  headerCellClassName?: string;
  bodyCellClassName?: string;
  wrapperClassName?: string;
  tableClassName?: string;
  rowClassName?: string;
};

export function DataTable({
  columns,
  rows,
  headerCellClassName = "px-4 py-3 text-left text-xs font-medium text-ink-secondary",
  bodyCellClassName = "px-4 py-3 align-middle text-ink",
  wrapperClassName = `overflow-x-auto ${surfaceCard}`,
  tableClassName = "w-full min-w-[40rem] text-sm",
  rowClassName,
}: DataTableProps) {
  return (
    <div className={wrapperClassName}>
      <table className={tableClassName}>
        <thead className="border-b border-line bg-surface-muted text-left">
          <tr>
            {columns.map((column) => (
              <th
                key={column.key}
                className={column.className ?? headerCellClassName}
              >
                {column.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody className={rowClassName ? "" : "divide-y divide-line"}>
          {rows.map((row) => (
            <tr
              key={row.id}
              className={
                rowClassName
                  ? `transition-colors duration-150 ${rowClassName}`
                  : "transition-colors duration-150 hover:bg-surface-muted"
              }
            >
              {row.cells.map((cell, index) => (
                <td
                  key={`${row.id}-${columns[index]?.key ?? index}`}
                  className={bodyCellClassName}
                >
                  {cell}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
