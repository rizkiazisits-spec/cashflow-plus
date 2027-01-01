import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query'
import { supabase } from '@/lib/supabase'
import { Budget, BudgetInput } from '@/types/budget'
import { useAuth } from '@/contexts/AuthContext'

const fetchBudgets = async (userId: string): Promise<Budget[]> => {
  const { data, error } = await supabase
    .from('budgets')
    .select('*')
    .eq('user_id', userId)
    .order('category', { ascending: true })

  if (error) throw new Error(error.message)
  return data.map((item: any) => ({
    id: item.id,
    category: item.category,
    amount: item.amount,
    month: item.month,
    spent: item.spent || 0,
    createdAt: item.created_at,
    updatedAt: item.updated_at,
  }))
}

// 23505 = unique_violation: satu budget per kategori per bulan.
const saveErrorMessage = (code: string) =>
  code === '23505'
    ? 'Budget untuk kategori dan bulan ini sudah ada. Silakan edit budget yang lama.'
    : 'Budget gagal disimpan. Periksa koneksi internet Anda lalu coba lagi.'

const addBudget = async (userId: string, input: BudgetInput) => {
  const { data, error } = await supabase
    .from('budgets')
    .insert({
      user_id: userId,
      category: input.category,
      amount: input.amount,
      month: input.month,
    })
    .select()
    .single()

  if (error) throw new Error(saveErrorMessage(error.code))
  return data as Budget
}

const editBudget = async (id: string, userId: string, input: Partial<BudgetInput>) => {
  const { data, error } = await supabase
    .from('budgets')
    .update({
      ...input,
      updated_at: new Date().toISOString(),
    })
    .eq('id', id)
    .eq('user_id', userId)
    .select()
    .single()

  if (error) throw new Error(saveErrorMessage(error.code))
  return data as Budget
}

const deleteBudget = async (id: string, userId: string) => {
  const { error } = await supabase
    .from('budgets')
    .delete()
    .eq('id', id)
    .eq('user_id', userId)

  if (error) throw new Error(error.message)
  return id
}

export function useBudgets() {
  const { user } = useAuth()
  const userId = user?.id
  const queryClient = useQueryClient()

  const {
    data: budgets = [],
    isLoading,
    error,
  } = useQuery({
    queryKey: ['budgets', userId],
    queryFn: () => fetchBudgets(userId!),
    enabled: !!userId,
  })

  const addMutation = useMutation({
    mutationFn: (input: BudgetInput) => addBudget(userId!, input),
    // Saat offline langsung gagal, bukan menunggu tanpa kabar.
    networkMode: 'always',
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['budgets', userId] })
    },
  })

  const editMutation = useMutation({
    mutationFn: ({ id, data }: { id: string; data: Partial<BudgetInput> }) =>
      editBudget(id, userId!, data),
    networkMode: 'always',
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['budgets', userId] })
    },
  })

  const deleteMutation = useMutation({
    mutationFn: (id: string) => deleteBudget(id, userId!),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['budgets', userId] })
    },
  })

  return {
    budgets,
    isLoading,
    error,
    addBudget: addMutation.mutateAsync,
    editBudget: editMutation.mutateAsync,
    deleteBudget: deleteMutation.mutateAsync,
    getBudgetByCategory: (category: string) => budgets.find((b) => b.category === category),
  }
}