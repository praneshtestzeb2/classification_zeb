package main

import (
	"fmt"

	"github.com/google/uuid"
	"github.com/sirupsen/logrus"
	_ "golang.org/x/text/language"
)

func main() {
	logrus.Info("classif regression fixture")
	fmt.Println(uuid.New())
}
