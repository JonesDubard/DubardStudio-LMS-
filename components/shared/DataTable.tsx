import type { ReactNode } from "react";
import {
  surfaceCard,
  tableBodyCell,
  tableHeaderCell,
  tableRow,
} from "@/lib/ui/styles";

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
  headerCellClassName = tableHeaderCell,
  bodyCellClassName = tableBodyCell,
  wrapperClassName = `overflow-x-auto ${surfaceCard}`,
  tableClassName = "w-full min-w-[40rem] text-sm",
  rowClassName = tableRow,
}: DataTableProps) {
  return (
    <div className={wrapperClassName}>
      <table className={tableClassName}>
        <thead className="border-b border-slate-200 bg-slate-50 text-left">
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
        <tbody>
          {rows.map((row) => (
            <tr key={row.id} className={rowClassName}>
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
