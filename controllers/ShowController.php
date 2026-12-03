<?php

require_once __DIR__ . '/../models/Show.php';

class ShowController
{
    private $showModel;

    public function __construct()
    {
        $this->showModel = new Show();
    }

    public function index()
    {

        $shows = $this->showModel->getAllWithPremieres();
        ob_start();
        include __DIR__ . '/../views/shows/index.php';
        $content = ob_get_clean();
        echo $content;
    }
}