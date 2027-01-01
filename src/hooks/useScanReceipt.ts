import { useState, useCallback } from 'react'
import Tesseract from 'tesseract.js'
import { supabase } from '@/lib/supabase'
import { receiptScanSchema, ReceiptScanData } from '@/lib/validations/receipt'

// Hanya pesan dari ScanError yang aman ditampilkan; error lain bisa berisi teks teknis.
class ScanError extends Error {}

async function requestExtraction(text: string): Promise<ReceiptScanData> {
  const { data } = await supabase.auth.getSession()
  const accessToken = data.session?.access_token
  if (!accessToken) {
    throw new ScanError('Sesi Anda sudah berakhir. Silakan login kembali.')
  }

  let response: Response
  try {
    response = await fetch('/api/scan-receipt', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${accessToken}`,
      },
      body: JSON.stringify({ text }),
    })
  } catch {
    throw new ScanError('Tidak bisa terhubung ke server. Periksa koneksi internet Anda lalu coba lagi.')
  }

  const payload = await response.json().catch(() => null)
  if (!response.ok) {
    throw new ScanError(
      typeof payload?.error === 'string'
        ? payload.error
        : 'Layanan scan sedang bermasalah. Silakan coba lagi atau isi manual.'
    )
  }

  const result = receiptScanSchema.safeParse(payload)
  if (!result.success) {
    throw new ScanError('Data struk tidak berhasil dibaca. Silakan coba lagi atau isi manual.')
  }
  return result.data
}

export function useScanReceipt() {
  const [loading, setLoading] = useState<boolean>(false)
  const [progress, setProgress] = useState<number>(0)
  const [statusText, setStatusText] = useState<string>('')
  const [error, setError] = useState<string | null>(null)

  const scanReceipt = useCallback(async (imageFile: File): Promise<ReceiptScanData> => {
    setLoading(true)
    setError(null)
    setProgress(0)
    setStatusText('Memulai pembacaan gambar...')

    try {
      setStatusText('Membaca teks dari gambar (OCR)...')
      
      // 1. Run Tesseract OCR with CDN workerPath & corePath to avoid CSP blob worker issues
      const ocrResult = await Tesseract.recognize(imageFile, 'ind', {
        workerPath: 'https://cdn.jsdelivr.net/npm/tesseract.js@5/dist/worker.min.js',
        corePath: 'https://cdn.jsdelivr.net/npm/tesseract.js-core@5/tesseract-core.wasm.js',
        logger: (m) => {
          if (m.status === 'recognizing text') {
            setProgress(Math.round((m.progress || 0) * 100))
          }
        },
      })

      const extractedText = ocrResult.data.text?.trim()
      if (!extractedText) {
        throw new ScanError('Teks dari struk tidak terdeteksi. Silakan coba foto yang lebih jelas.')
      }

      setStatusText('Mengekstrak data transaksi dengan AI...')
      setProgress(100)

      // 2. Ekstraksi data lewat server
      return await requestExtraction(extractedText)
    } catch (err: unknown) {
      const errorMessage =
        err instanceof ScanError
          ? err.message
          : 'Terjadi kesalahan saat memproses scan struk. Silakan coba lagi atau isi manual.'
      setError(errorMessage)
      throw new Error(errorMessage)
    } finally {
      setLoading(false)
      setStatusText('')
    }
  }, [])

  return {
    scanReceipt,
    loading,
    progress,
    statusText,
    error,
    setError,
  }
}
