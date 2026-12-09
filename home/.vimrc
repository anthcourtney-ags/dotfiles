" minimal sane defaults — plugin-free, iterate over time

" ─── Behavior ────────────────────────────────────────────────────────────────
set nocompatible
set encoding=utf-8
set hidden                  " switch buffers without forcing a save
set autoread                " reload files changed outside vim
set backspace=indent,eol,start
set clipboard=unnamed       " share with system clipboard
set mouse=a
set ttimeoutlen=10          " matches tmux escape-time, no Esc lag
set updatetime=300

" ─── Files / undo ────────────────────────────────────────────────────────────
set undofile
set undodir=~/.vim/undo
set noswapfile
set nobackup
silent! call mkdir(expand('~/.vim/undo'), 'p', 0700)

" ─── Display ─────────────────────────────────────────────────────────────────
syntax on
set number relativenumber
set cursorline
set scrolloff=4 sidescrolloff=8
set wrap linebreak
set showmatch
set termguicolors
set background=dark
set laststatus=2 ruler showcmd

" ─── Search ──────────────────────────────────────────────────────────────────
set ignorecase smartcase
set incsearch hlsearch

" ─── Indent ──────────────────────────────────────────────────────────────────
set expandtab
set tabstop=2 shiftwidth=2 softtabstop=2
set autoindent smartindent
set shiftround

" ─── Splits ──────────────────────────────────────────────────────────────────
set splitright splitbelow

" ─── Keymaps ─────────────────────────────────────────────────────────────────
let mapleader = " "
" jk → Esc (matches the zsh-vi-mode binding)
inoremap jk <Esc>
" clear search highlight on Esc
nnoremap <silent> <Esc> :nohlsearch<CR>
" pane navigation, vi-style
nnoremap <C-h> <C-w>h
nnoremap <C-j> <C-w>j
nnoremap <C-k> <C-w>k
nnoremap <C-l> <C-w>l
" quick save/quit
nnoremap <leader>w :w<CR>
nnoremap <leader>q :q<CR>
