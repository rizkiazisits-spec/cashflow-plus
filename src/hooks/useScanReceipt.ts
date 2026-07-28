import { useState, useCallback } from 'react'
import Tesseract from 'tesseract.js'
import { receiptScanSchema, ReceiptScanData } from '@/lib/validations/receipt'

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
      const apiKey = import.meta.env.VITE_DEEPSEEK_API_KEY
      if (!apiKey || apiKey.trim() === '') {
        throw new Error('API key tidak ditemukan. Pastikan VITE_DEEPSEEK_API_KEY telah diatur di environment variable.')
      }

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
        throw new Error('Teks dari struk tidak terdeteksi. Silakan coba foto yang lebih jelas.')
      }

      setStatusText('Mengekstrak data transaksi dengan AI...')
      setProgress(100)

      // 2. DeepSeek API call
      const todayStr = new Date().toISOString().split('T')[0]
      const promptText = `Ekstrak informasi dari teks struk ini: ${extractedText}. Berikan JSON: amount (number), date (YYYY-MM-DD), description (string). Jika tanggal tidak ditemukan di struk, gunakan tanggal hari ini (${todayStr}).`

      const response = await fetch('https://api.deepseek.com/v1/chat/completions', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${apiKey.trim()}`,
        },
        body: JSON.stringify({
          model: 'deepseek-chat',
          messages: [
            {
              role: 'system',
              content: 'Kamu adalah asisten AI pengekstrak data struk transaksi. Selalu kembalikan respon HANYA berupa JSON valid tanpa format markdown atau penjelasan teks tambahan.',
            },
            {
              role: 'user',
              content: promptText,
            },
          ],
          response_format: { type: 'json_object' },
          temperature: 0.1,
        }),
      })

      if (!response.ok) {
        let errMessage = `Gagal menghubungi DeepSeek API (Status: ${response.status})`
        try {
          const errData = await response.json()
          if (errData?.error?.message) {
            errMessage = errData.error.message
          }
        } catch {
          // ignore json parse error on response failure
        }
        throw new Error(errMessage)
      }

      const resData = await response.json()
      const rawContent = resData.choices?.[0]?.message?.content || ''

      if (!rawContent) {
        throw new Error('Respon dari AI kosong.')
      }

      // Clean string from markdown ```json ``` wrappers if present
      const cleanJsonString = rawContent.replace(/```json\s?|\s?```/g, '').trim()
      const parsedJson = JSON.parse(cleanJsonString)

      // Validate & format output
      const result: ReceiptScanData = receiptScanSchema.parse({
        amount: typeof parsedJson.amount === 'number' ? parsedJson.amount : Number(parsedJson.amount) || 0,
        date: typeof parsedJson.date === 'string' && parsedJson.date ? parsedJson.date : todayStr,
        description: typeof parsedJson.description === 'string' && parsedJson.description ? parsedJson.description : 'Struk Transaksi',
      })

      return result
    } catch (err: unknown) {
      let errorMessage = 'Terjadi kesalahan saat memproses scan struk.'
      if (err instanceof Error) {
        errorMessage = err.message
      }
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
