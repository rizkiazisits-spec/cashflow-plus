import { z } from 'zod'

export const receiptScanSchema = z.object({
  amount: z.number().min(0, 'Nominal tidak boleh negatif'),
  date: z.string().min(1, 'Tanggal wajib diisi'),
  description: z.string().min(1, 'Deskripsi wajib diisi'),
})

export type ReceiptScanData = z.infer<typeof receiptScanSchema>
